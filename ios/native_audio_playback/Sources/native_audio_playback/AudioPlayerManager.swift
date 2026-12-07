import AVFoundation
import MediaPlayer

struct AudioMetadataInfo {
    let title: String
    let artist: String?
    let album: String?
    let artworkUrl: String?
    let fallbackArtworkAsset: String?
}

class AudioPlayerManager: NSObject {
    private var player: AVPlayer?
    private var playerItem: AVPlayerItem?
    private var timeObserver: Any?
    private var eventCallback: (([String: Any]) -> Void)?

    private let audioSessionManager = AudioSessionManager()
    private let remoteCommandManager = RemoteCommandManager()
    private let nowPlayingManager = NowPlayingManager()

    private var currentMetadata: AudioMetadataInfo?
    private var isPlaying = false
    private var currentSpeed: Float = 1.0

    /// 인터럽션 직전에 재생 중이었는지. 시스템이 재개를 허용할 때만 되돌린다.
    private var wasPlayingBeforeInterruption = false

    init(eventCallback: @escaping ([String: Any]) -> Void) {
        self.eventCallback = eventCallback
        super.init()
        setupRemoteCommands()
        setupSessionCallbacks()
    }

    /// 전화 수신·다른 앱 재생·이어폰 분리로 iOS 가 재생을 멈췄을 때 앱 상태를 맞춘다.
    /// 연결하지 않으면 실제로는 멈췄는데 UI 만 "재생 중" 으로 남는다.
    private func setupSessionCallbacks() {
        audioSessionManager.onInterrupted = { [weak self] in
            guard let self, self.isPlaying else { return }
            self.wasPlayingBeforeInterruption = true
            // 시스템이 이미 멈춘 뒤다. 상태만 맞춘다.
            self.isPlaying = false
            self.sendEvent(type: "state", data: ["state": "paused"])
            self.updateNowPlaying()
        }

        audioSessionManager.onInterruptionEndedShouldResume = { [weak self] in
            guard let self, self.wasPlayingBeforeInterruption else { return }
            self.wasPlayingBeforeInterruption = false
            self.play()
        }

        audioSessionManager.onOutputDeviceDisconnected = { [weak self] in
            guard let self, self.isPlaying else { return }
            // 이어폰을 뽑았다. 자동 재개는 하지 않는다 — 스피커로 갑자기
            // 크게 울리는 것이 사용자가 원하는 동작이 아니다.
            self.wasPlayingBeforeInterruption = false
            self.pause()
        }
    }

    func setUrl(_ urlString: String, metadata: AudioMetadataInfo?, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: urlString) else {
            sendEvent(type: "error", data: ["message": "Invalid URL"])
            completion(false)
            return
        }

        sendEvent(type: "state", data: ["state": "loading"])

        // Clean up previous item
        removePlayerObservers()
        player?.pause()
        nowPlayingManager.invalidatePendingArtwork()

        currentMetadata = metadata

        // Create new player item
        playerItem = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: playerItem)

        addPlayerObservers()

        // Wait for item to be ready
        playerItem?.addObserver(self, forKeyPath: #keyPath(AVPlayerItem.status), options: [.new], context: nil)

        completion(true)
    }

    func play() {
        audioSessionManager.activate()
        addTimeObserverIfNeeded()
        player?.play()
        player?.rate = currentSpeed
        isPlaying = true

        // 아이템이 아직 준비되지 않았으면 playing 을 보내지 않는다. 준비 전에 보내면
        // 소리는 안 나는데 UI 만 "재생 중" 으로 바뀌어, 같은 조작인데도 Android 와
        // 체감이 달라진다. 준비되는 순간 observeValue(.readyToPlay) 가 isPlaying 을
        // 보고 playing 을 대신 보낸다.
        if playerItem?.status == .readyToPlay {
            sendEvent(type: "state", data: ["state": "playing"])
        }

        updateNowPlaying()
    }

    func setSpeed(_ speed: Float) {
        currentSpeed = speed
        if isPlaying {
            player?.rate = speed
        }
        updateNowPlaying()
    }

    private func addTimeObserverIfNeeded() {
        guard timeObserver == nil, let player = player else { return }
        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self, let positionMs = self.millisecondsOrNil(time.seconds) else { return }
            self.sendEvent(type: "position", data: ["positionMs": positionMs])
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        sendEvent(type: "state", data: ["state": "paused"])
        updateNowPlaying()
    }

    func stop() {
        player?.pause()
        player?.seek(to: .zero)
        isPlaying = false
        sendEvent(type: "state", data: ["state": "idle"])
        nowPlayingManager.clear()
        audioSessionManager.deactivate()
        removeTimeObserver()
    }

    private func removeTimeObserver() {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
    }

    func seek(to timeInSeconds: TimeInterval) {
        let time = CMTime(seconds: timeInSeconds, preferredTimescale: 1000)
        player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            self?.updateNowPlaying()
        }
    }

    /// 플레이어 리소스만 해제한다. 매니저는 살아 있고 다음 setUrl 에서 다시 만든다.
    func release() {
        removePlayerObservers()
        player?.pause()
        player = nil
        playerItem = nil
        isPlaying = false
        wasPlayingBeforeInterruption = false
        nowPlayingManager.clear()
        audioSessionManager.deactivate()
    }

    /// 완전 해제. 원격 명령과 세션 관찰까지 걷어낸다.
    func dispose() {
        release()
        remoteCommandManager.disable()
        audioSessionManager.dispose()
    }

    // MARK: - Private Methods

    private func setupRemoteCommands() {
        remoteCommandManager.setup(
            onPlay: { [weak self] in
                self?.play()
                return true
            },
            onPause: { [weak self] in
                self?.pause()
                return true
            },
            onSeek: { [weak self] position in
                self?.seek(to: position)
                return true
            }
        )
    }

    private func addPlayerObservers() {
        addTimeObserverIfNeeded()

        // Playback finished observer
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerDidFinishPlaying),
            name: .AVPlayerItemDidPlayToEndTime,
            object: playerItem
        )
    }

    private func removePlayerObservers() {
        removeTimeObserver()
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: playerItem)

        playerItem?.removeObserver(self, forKeyPath: #keyPath(AVPlayerItem.status))
    }

    @objc private func playerDidFinishPlaying() {
        isPlaying = false
        sendEvent(type: "state", data: ["state": "completed"])
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if keyPath == #keyPath(AVPlayerItem.status) {
            guard let item = object as? AVPlayerItem else { return }

            switch item.status {
            case .readyToPlay:
                // duration 이 아직 확정되지 않으면(NaN) 보내지 않는다. 확정되는 시점에
                // 다시 readyToPlay 가 오거나, 그 전까지는 UI 가 0 을 유지한다.
                if let durationMs = millisecondsOrNil(item.duration.seconds) {
                    sendEvent(type: "duration", data: ["durationMs": durationMs])
                }
                // 이미 재생 중이면 ready 대신 playing 이벤트 발송
                let state = isPlaying ? "playing" : "ready"
                sendEvent(type: "state", data: ["state": state])
            case .failed:
                sendEvent(type: "error", data: ["message": item.error?.localizedDescription ?? "Unknown error"])
                sendEvent(type: "state", data: ["state": "error"])
            case .unknown:
                break
            @unknown default:
                break
            }
        }
    }

    private func updateNowPlaying() {
        guard let metadata = currentMetadata,
              let item = playerItem else { return }

        // NaN 을 MPNowPlayingInfo 에 넣으면 잠금화면 진행바가 깨진다.
        let duration = item.duration.seconds.isFinite ? item.duration.seconds : 0
        let rawCurrentTime = player?.currentTime().seconds ?? 0
        let currentTime = rawCurrentTime.isFinite ? rawCurrentTime : 0
        let rate = isPlaying ? Double(currentSpeed) : 0.0

        nowPlayingManager.update(
            title: metadata.title,
            artist: metadata.artist,
            album: metadata.album,
            duration: duration,
            currentTime: currentTime,
            rate: rate,
            artworkUrl: metadata.artworkUrl,
            fallbackArtworkAsset: metadata.fallbackArtworkAsset
        )
    }

    /// `CMTime.seconds` 는 duration 미확정(라이브/스트리밍)이나 seek 직후에 NaN /
    /// infinite 가 될 수 있다. Swift 의 `Int(Double.nan)` 은 fatal error 라 그대로
    /// 변환하면 앱이 죽는다.
    private func millisecondsOrNil(_ seconds: Double) -> Int? {
        guard seconds.isFinite else { return nil }
        let milliseconds = seconds * 1000
        guard milliseconds >= Double(Int.min), milliseconds <= Double(Int.max) else { return nil }
        return Int(milliseconds)
    }

    private func sendEvent(type: String, data: [String: Any] = [:]) {
        var event = data
        event["type"] = type
        eventCallback?(event)
    }
}
