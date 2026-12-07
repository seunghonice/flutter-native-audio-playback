package io.github.seunghonice.native_audio_playback

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class NativeAudioPlaybackPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private lateinit var context: Context
    private var assetPathForName: ((String) -> String)? = null
    private var eventSink: EventChannel.EventSink? = null
    private var audioService: AudioService? = null
    private var isBound = false

    /**
     * 바인딩이 끝나기를 기다리는 init 호출들.
     *
     * bindService 는 비동기다. 연결 전에 result 를 돌려주면 Dart 는 준비가 끝난 줄
     * 알고 setUrl/play 를 부르는데, 그때 audioService 가 아직 null 이라 `?.` 로
     * 조용히 무시된다 — 앱 시작 직후 재생 버튼이 먹통이 되는 원인이다.
     */
    private val pendingInitResults = mutableListOf<MethodChannel.Result>()

    private val serviceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            val binder = service as AudioService.LocalBinder
            audioService = binder.getService()
            audioService?.setEventCallback { event ->
                eventSink?.success(event)
            }
            isBound = true

            pendingInitResults.forEach { it.success(null) }
            pendingInitResults.clear()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            // 프로세스가 죽어 연결만 끊긴 상태다. 바인딩 자체는 살아 있으므로
            // isBound 를 내리면 안 된다 — 내리면 unbindService 를 건너뛰어 샌다.
            audioService = null

            failPendingInits("오디오 서비스 연결이 끊겼습니다")
        }
    }

    private fun failPendingInits(message: String) {
        pendingInitResults.forEach { it.error("AUDIO_SERVICE_UNAVAILABLE", message, null) }
        pendingInitResults.clear()
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        assetPathForName = binding.flutterAssets::getAssetFilePathByName

        methodChannel = MethodChannel(binding.binaryMessenger, "io.github.seunghonice.native_audio_playback/methods")
        methodChannel.setMethodCallHandler(this)

        eventChannel = EventChannel(binding.binaryMessenger, "io.github.seunghonice.native_audio_playback/events")
        eventChannel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        assetPathForName = null
        // 응답을 기다리는 호출을 남겨두면 Dart 쪽 Future 가 영원히 완료되지 않는다.
        failPendingInits("오디오 플러그인이 해제되었습니다")
        unbindService()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val notificationChannelId = call.argument<String>("androidNotificationChannelId")
                AudioService.configureNotificationChannelId(notificationChannelId)
                // 이미 연결돼 있으면 즉시, 아니면 연결된 뒤에 응답한다.
                if (audioService != null) {
                    result.success(null)
                } else {
                    pendingInitResults.add(result)
                    bindService()
                }
            }
            "setUrl" -> {
                val url = call.argument<String>("url")
                val metadata = call.argument<Map<String, Any?>>("metadata")?.toMutableMap()?.apply {
                    val fallbackArtworkAsset = this["fallbackArtworkAsset"] as? String
                    if (fallbackArtworkAsset != null) {
                        this["fallbackArtworkAsset"] = assetPathForName?.invoke(fallbackArtworkAsset)
                    }
                }
                if (url == null) {
                    result.error("INVALID_ARGS", "URL is required", null)
                    return
                }
                audioService?.setUrl(url, metadata)
                result.success(null)
            }
            "play" -> {
                startForegroundService()
                audioService?.play()
                result.success(null)
            }
            "pause" -> {
                audioService?.pause()
                result.success(null)
            }
            "stop" -> {
                audioService?.stop()
                stopForegroundService()
                result.success(null)
            }
            "seek" -> {
                val positionMs = call.argument<Int>("positionMs")
                if (positionMs == null) {
                    result.error("INVALID_ARGS", "Position is required", null)
                    return
                }
                audioService?.seek(positionMs.toLong())
                result.success(null)
            }
            "setSpeed" -> {
                val speed = call.argument<Double>("speed")
                if (speed == null) {
                    result.error("INVALID_ARGS", "Speed is required", null)
                    return
                }
                audioService?.setSpeed(speed.toFloat())
                result.success(null)
            }
            // 플레이어 리소스만 해제. 서비스 바인딩은 유지해 재사용할 수 있다.
            "release" -> {
                audioService?.release()
                stopForegroundService()
                result.success(null)
            }
            // 완전 해제. 다시 쓰려면 init 부터 해야 한다.
            "dispose" -> {
                audioService?.dispose()
                stopForegroundService()
                unbindService()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        audioService?.setEventCallback { event ->
            eventSink?.success(event)
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun bindService() {
        if (!isBound) {
            val intent = Intent(context, AudioService::class.java)
            context.bindService(intent, serviceConnection, Context.BIND_AUTO_CREATE)
        }
    }

    private fun startForegroundService() {
        val intent = Intent(context, AudioService::class.java)
        ContextCompat.startForegroundService(context, intent)
    }

    private fun stopForegroundService() {
        val intent = Intent(context, AudioService::class.java)
        context.stopService(intent)
    }

    private fun unbindService() {
        if (isBound) {
            context.unbindService(serviceConnection)
            isBound = false
        }
    }
}
