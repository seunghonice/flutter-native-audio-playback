package io.github.seunghonice.native_audio_playback

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaStyleNotificationHelper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

class AudioService : Service() {
    private val binder = LocalBinder()
    private var player: ExoPlayer? = null
    private var mediaSession: MediaSession? = null
    private var eventCallback: ((Map<String, Any?>) -> Unit)? = null
    private val handler = Handler(Looper.getMainLooper())
    private var positionUpdateRunnable: Runnable? = null
    private val coroutineScope = CoroutineScope(Dispatchers.Main + Job())

    private var currentMetadata: AudioMetadata? = null
    private var isStopped = true
    private var artworkBitmap: Bitmap? = null
    private var artworkData: ByteArray? = null
    private var loadedArtworkUrl: String? = null
    private var requestedArtworkUrl: String? = null
    private var failedArtworkUrl: String? = null
    private var artworkGeneration = 0L
    private var artworkJob: Job? = null

    companion object {
        private const val NOTIFICATION_ID = 1001
        private const val DEFAULT_NOTIFICATION_CHANNEL_ID = "native_audio_playback"
        private const val POSITION_UPDATE_INTERVAL = 500L
        private const val ARTWORK_TIMEOUT_MS = 15_000
        private const val ARTWORK_MAX_EDGE_PX = 512
        private const val ARTWORK_MAX_BYTES = 5 * 1024 * 1024
        private const val MEDIA_ARTWORK_MAX_BYTES = 512 * 1024

        @Volatile
        private var configuredNotificationChannelId = DEFAULT_NOTIFICATION_CHANNEL_ID

        fun configureNotificationChannelId(channelId: String?) {
            configuredNotificationChannelId = channelId?.takeIf(String::isNotBlank)
                ?: DEFAULT_NOTIFICATION_CHANNEL_ID
        }
    }

    private val notificationChannelId = configuredNotificationChannelId

    inner class LocalBinder : Binder() {
        fun getService(): AudioService = this@AudioService
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        initializePlayer()
    }

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION_ID, buildNotification())
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        super.onDestroy()
        dispose()
        coroutineScope.cancel()
    }

    fun setEventCallback(callback: (Map<String, Any?>) -> Unit) {
        eventCallback = callback
    }

    fun setUrl(url: String, metadata: Map<String, Any?>?) {
        // release() 로 해제된 뒤에도 다시 쓸 수 있어야 한다.
        if (player == null) initializePlayer()

        sendEvent("state", mapOf("state" to "loading"))

        currentMetadata = metadata?.let {
            AudioMetadata(
                title = (it["title"] as? String)?.takeIf { title -> title.isNotBlank() } ?: "Unknown",
                artist = it["artist"] as? String,
                album = it["album"] as? String,
                artworkUrl = validArtworkUrl(it["artworkUrl"] as? String),
                fallbackArtworkAsset = it["fallbackArtworkAsset"] as? String
            )
        }
        isStopped = false
        failedArtworkUrl = null

        configureArtwork(currentMetadata)

        val mediaItem = MediaItem.Builder()
            .setUri(url)
            .setMediaMetadata(buildMediaMetadata())
            .build()

        player?.setMediaItem(mediaItem)
        player?.prepare()
    }

    fun play() {
        isStopped = false
        currentMetadata?.artworkUrl?.let(::loadArtwork)
        player?.playWhenReady = true
        updateNotification()
        startPositionUpdates()
    }

    fun pause() {
        player?.playWhenReady = false
        stopPositionUpdates()
        updateNotification()
    }

    fun stop() {
        player?.stop()
        player?.seekTo(0)
        stopPositionUpdates()
        isStopped = true
        artworkGeneration += 1
        artworkJob?.cancel()
        artworkJob = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
        sendEvent("state", mapOf("state" to "idle"))
        // 리소스는 유지 - dispose()에서만 해제
    }

    fun seek(positionMs: Long) {
        player?.seekTo(positionMs)
    }

    fun setSpeed(speed: Float) {
        player?.setPlaybackParameters(PlaybackParameters(speed))
    }

    /**
     * 플레이어 리소스만 해제한다. 서비스는 살아 있고, 다음 setUrl 에서 다시 만든다.
     */
    fun release() {
        isStopped = true
        stopPositionUpdates()
        mediaSession?.release()
        player?.release()
        player = null
        mediaSession = null
        // recycle 하지 않는다. 알림이 아직 이 비트맵을 참조하고 있으면
        // "trying to use a recycled bitmap" 으로 죽는다. GC 에 맡긴다.
        artworkJob?.cancel()
        artworkJob = null
        artworkGeneration += 1
        artworkBitmap = null
        artworkData = null
        loadedArtworkUrl = null
        requestedArtworkUrl = null
        failedArtworkUrl = null
        currentMetadata = null
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    fun dispose() = release()

    private fun initializePlayer() {
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        player = ExoPlayer.Builder(this)
            .setAudioAttributes(audioAttributes, true)
            .build().apply {
            addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) {
                    val state = when (playbackState) {
                        Player.STATE_IDLE -> "idle"
                        Player.STATE_BUFFERING -> "loading"
                        Player.STATE_READY -> if (isPlaying) "playing" else "ready"
                        Player.STATE_ENDED -> "completed"
                        else -> "idle"
                    }
                    sendEvent("state", mapOf("state" to state))

                    if (playbackState == Player.STATE_READY) {
                        // duration 이 아직 확정되지 않으면 C.TIME_UNSET(Long.MIN_VALUE)이다.
                        // toInt() 하면 0 이 되어 UI 가 "0초짜리 오디오" 로 보인다.
                        if (duration != C.TIME_UNSET) {
                            sendEvent("duration", mapOf("durationMs" to duration))
                        }
                    }

                    if (playbackState == Player.STATE_ENDED) {
                        stopPositionUpdates()
                        stopForeground(STOP_FOREGROUND_REMOVE)
                    }
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    if (isPlaying) {
                        this@AudioService.isStopped = false
                        currentMetadata?.artworkUrl?.let(::loadArtwork)
                    }
                    // 재버퍼링 중에도 isPlaying 은 false 가 된다. 그대로 paused 를 보내면
                    // 버퍼링인데 UI 에 일시정지 아이콘이 뜬다. 재생 의사(playWhenReady)가
                    // 남아 있고 버퍼링 중이면 loading 으로 알린다.
                    val state = when {
                        isPlaying -> "playing"
                        playWhenReady && playbackState == Player.STATE_BUFFERING -> "loading"
                        else -> "paused"
                    }
                    sendEvent("state", mapOf("state" to state))
                    updateNotification()

                    // 알림/잠금화면에서 재생하면 play() 를 거치지 않으므로
                    // 여기서 위치 갱신을 켜고 꺼야 앱 안 프로그레스바가 따라온다.
                    if (isPlaying) startPositionUpdates() else stopPositionUpdates()
                }

                override fun onPlayerError(error: PlaybackException) {
                    // 이게 없으면 재생 실패가 Dart 로 전달되지 않아 로딩 스피너가
                    // 무한히 돈다. STATE_IDLE 만 와서는 실패인지 정지인지 구분되지 않는다.
                    stopPositionUpdates()
                    sendEvent(
                        "error",
                        mapOf("message" to (error.message ?: error.errorCodeName))
                    )
                    sendEvent("state", mapOf("state" to "error"))
                }
            })
        }

        mediaSession = MediaSession.Builder(this, player!!)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                notificationChannelId,
                "Audio Playback",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Audio playback controls"
                setShowBadge(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun updateNotification() {
        if (isStopped) {
            getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
            return
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = PendingIntent.getActivity(
            this, 0, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(this, notificationChannelId)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(currentMetadata?.title ?: "Audio")
            .setContentText(currentMetadata?.artist ?: "")
            .setContentIntent(pendingIntent)
            .setOngoing(player?.isPlaying == true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)

        artworkBitmap?.let { builder.setLargeIcon(it) }

        mediaSession?.let { session ->
            builder.setStyle(
                MediaStyleNotificationHelper.MediaStyle(session)
            )
        }

        return builder.build()
    }

    private fun startPositionUpdates() {
        stopPositionUpdates()
        positionUpdateRunnable = object : Runnable {
            override fun run() {
                player?.let {
                    // Int 로 좁히면 24.8일 이상에서 넘친다. Long 그대로 보낸다.
                    sendEvent("position", mapOf("positionMs" to it.currentPosition))
                }
                handler.postDelayed(this, POSITION_UPDATE_INTERVAL)
            }
        }
        handler.post(positionUpdateRunnable!!)
    }

    private fun stopPositionUpdates() {
        positionUpdateRunnable?.let { handler.removeCallbacks(it) }
        positionUpdateRunnable = null
    }

    private fun configureArtwork(metadata: AudioMetadata?) {
        val artworkUrl = metadata?.artworkUrl
        if (artworkUrl != requestedArtworkUrl) {
            artworkGeneration += 1
            artworkJob?.cancel()
            artworkJob = null
            requestedArtworkUrl = artworkUrl
            failedArtworkUrl = null
        }

        val remoteArtworkIsCached = artworkUrl != null && artworkUrl == loadedArtworkUrl && artworkBitmap != null
        if (!remoteArtworkIsCached) {
            val fallback = metadata?.fallbackArtworkAsset?.let(::loadAssetArtwork)
            artworkBitmap = fallback?.bitmap
            artworkData = fallback?.data
            loadedArtworkUrl = null
        }

        if (artworkUrl != null && !remoteArtworkIsCached) loadArtwork(artworkUrl)
    }

    private fun loadArtwork(url: String) {
        if (url == loadedArtworkUrl || url == failedArtworkUrl || artworkJob?.isActive == true) return

        val generation = artworkGeneration
        artworkJob = coroutineScope.launch {
            try {
                val artwork = withContext(Dispatchers.IO) { downloadArtwork(url) }
                if (generation == artworkGeneration && requestedArtworkUrl == url && currentMetadata != null && !isStopped) {
                    if (artwork == null) {
                        failedArtworkUrl = url
                    } else {
                        artworkBitmap = artwork.bitmap
                        artworkData = artwork.data
                        loadedArtworkUrl = url
                        updateCurrentMediaMetadata()
                        updateNotification()
                    }
                }
            } catch (_: Exception) {
                // 원격 표지는 부가 정보다. 실패하면 로컬 폴백을 유지한다.
                if (generation == artworkGeneration && requestedArtworkUrl == url) failedArtworkUrl = url
            }
        }
    }

    private fun loadAssetArtwork(assetPath: String): DecodedArtwork? {
        return try {
            val data = assets.open(assetPath).use { readBoundedBytes(it) } ?: return null
            decodeArtwork(data)
        } catch (_: Exception) {
            null
        }
    }

    private fun downloadArtwork(url: String): DecodedArtwork? {
        val parsedUrl = validArtworkUrl(url) ?: return null
        val connection = URL(parsedUrl).openConnection() as? HttpURLConnection ?: return null
        connection.connectTimeout = ARTWORK_TIMEOUT_MS
        connection.readTimeout = ARTWORK_TIMEOUT_MS
        return try {
            if (connection.responseCode != HttpURLConnection.HTTP_OK) return null
            if (connection.contentLength > ARTWORK_MAX_BYTES) return null
            val data = connection.inputStream.use { readBoundedBytes(it) } ?: return null
            decodeArtwork(data)
        } finally {
            connection.disconnect()
        }
    }

    private fun readBoundedBytes(input: InputStream): ByteArray? {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
        var totalBytes = 0
        while (true) {
            val bytesRead = input.read(buffer)
            if (bytesRead < 0) break
            totalBytes += bytesRead
            if (totalBytes > ARTWORK_MAX_BYTES) return null
            output.write(buffer, 0, bytesRead)
        }
        return output.toByteArray()
    }

    private fun decodeArtwork(data: ByteArray): DecodedArtwork? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        val longestEdge = maxOf(bounds.outWidth, bounds.outHeight)
        var sampleSize = 1
        while (longestEdge / sampleSize > ARTWORK_MAX_EDGE_PX) sampleSize *= 2

        val bitmap = BitmapFactory.decodeByteArray(
            data,
            0,
            data.size,
            BitmapFactory.Options().apply { inSampleSize = sampleSize }
        ) ?: return null
        return DecodedArtwork(bitmap, encodeForMediaSession(bitmap))
    }

    private fun encodeForMediaSession(bitmap: Bitmap): ByteArray? {
        var source = bitmap
        repeat(5) {
            val output = ByteArrayOutputStream()
            if (!source.compress(Bitmap.CompressFormat.PNG, 100, output)) return null
            if (output.size() <= MEDIA_ARTWORK_MAX_BYTES) return output.toByteArray()

            val nextWidth = source.width / 2
            val nextHeight = source.height / 2
            if (nextWidth < 1 || nextHeight < 1) return null
            source = Bitmap.createScaledBitmap(source, nextWidth, nextHeight, true)
        }
        return null
    }

    private fun validArtworkUrl(value: String?): String? {
        val candidate = value?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val uri = Uri.parse(candidate)
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme !in setOf("http", "https") || uri.host.isNullOrBlank()) return null
        return scheme + candidate.substring(candidate.indexOf(':'))
    }

    private fun buildMediaMetadata(): MediaMetadata {
        val metadata = currentMetadata
        val artist = metadata?.artist?.takeIf { it.isNotBlank() } ?: if (metadata == null) null else ""
        return MediaMetadata.Builder()
            .setTitle(metadata?.title)
            .setArtist(artist)
            .setAlbumTitle(metadata?.album)
            .apply { artworkData?.let { setArtworkData(it, MediaMetadata.PICTURE_TYPE_FRONT_COVER) } }
            .build()
    }

    private fun updateCurrentMediaMetadata() {
        val currentPlayer = player ?: return
        val itemIndex = currentPlayer.currentMediaItemIndex
        val currentItem = currentPlayer.currentMediaItem ?: return
        if (itemIndex < 0) return

        val updatedItem = currentItem.buildUpon().setMediaMetadata(buildMediaMetadata()).build()
        currentPlayer.replaceMediaItem(itemIndex, updatedItem)
    }

    private fun sendEvent(type: String, data: Map<String, Any?> = emptyMap()) {
        val event = data.toMutableMap()
        event["type"] = type
        eventCallback?.invoke(event)
    }

    private data class AudioMetadata(
        val title: String,
        val artist: String?,
        val album: String?,
        val artworkUrl: String?,
        val fallbackArtworkAsset: String?
    )

    private data class DecodedArtwork(val bitmap: Bitmap, val data: ByteArray?)
}
