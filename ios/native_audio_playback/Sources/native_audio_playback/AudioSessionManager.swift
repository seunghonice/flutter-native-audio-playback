import AVFoundation

/// 오디오 세션 활성화와 **인터럽션/라우트 변경** 처리를 담당한다.
///
/// 인터럽션(전화 수신, 다른 앱 재생)과 라우트 변경(이어폰 분리)은 iOS 가 재생을
/// 멈추지만 앱에는 아무것도 알려주지 않는다. 관찰하지 않으면 실제로는 멈췄는데
/// UI 만 "재생 중" 으로 남는다. Android 는 ExoPlayer 의 handleAudioFocus 가
/// 같은 일을 해주고 있어, 관찰을 붙여야 두 플랫폼 동작이 맞는다.
class AudioSessionManager {
    /// 인터럽션으로 재생이 중단됐을 때. 시스템이 이미 멈춘 뒤 호출된다.
    var onInterrupted: (() -> Void)?

    /// 인터럽션이 끝나고 재개해도 된다고 시스템이 알려줄 때만 호출된다.
    var onInterruptionEndedShouldResume: (() -> Void)?

    /// 이어폰 분리처럼 출력 장치가 사라져 재생이 멈춰야 할 때.
    var onOutputDeviceDisconnected: (() -> Void)?

    private var isObserving = false

    func activate() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            startObservingIfNeeded()
        } catch {
            NSLog("[NativeAudioPlayback] 오디오 세션 활성화 실패: \(error)")
        }
    }

    func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            NSLog("[NativeAudioPlayback] 오디오 세션 해제 실패: \(error)")
        }
    }

    func dispose() {
        NotificationCenter.default.removeObserver(self)
        isObserving = false
    }

    // MARK: - Private

    private func startObservingIfNeeded() {
        guard !isObserving else { return }
        isObserving = true

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

        switch type {
        case .began:
            onInterrupted?()
        case .ended:
            // shouldResume 이 없으면 사용자가 다른 앱을 계속 듣고 있다는 뜻이라
            // 멋대로 재개하면 안 된다.
            guard let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt else { return }
            if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume) {
                onInterruptionEndedShouldResume?()
            }
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }

        // 이어폰을 뽑으면 iOS 가 재생을 멈춘다. 앱 상태도 맞춰야 한다.
        if reason == .oldDeviceUnavailable {
            onOutputDeviceDisconnected?()
        }
    }
}
