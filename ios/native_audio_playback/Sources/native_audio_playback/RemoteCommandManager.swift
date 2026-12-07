import MediaPlayer

class RemoteCommandManager {
    private var onPlay: (() -> Bool)?
    private var onPause: (() -> Bool)?
    private var onSeek: ((TimeInterval) -> Bool)?

    func setup(
        onPlay: @escaping () -> Bool,
        onPause: @escaping () -> Bool,
        onSeek: @escaping (TimeInterval) -> Bool
    ) {
        self.onPlay = onPlay
        self.onPause = onPause
        self.onSeek = onSeek

        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            return (self?.onPlay?() ?? false) ? .success : .commandFailed
        }

        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            return (self?.onPause?() ?? false) ? .success : .commandFailed
        }

        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            return (self?.onSeek?(positionEvent.positionTime) ?? false) ? .success : .commandFailed
        }

        // Skip forward/backward
        commandCenter.skipForwardCommand.isEnabled = true
        commandCenter.skipForwardCommand.preferredIntervals = [5]
        commandCenter.skipForwardCommand.addTarget { [weak self] event in
            guard let skipEvent = event as? MPSkipIntervalCommandEvent,
                  let currentTime = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? TimeInterval else {
                return .commandFailed
            }
            let newPosition = currentTime + skipEvent.interval
            return (self?.onSeek?(newPosition) ?? false) ? .success : .commandFailed
        }

        commandCenter.skipBackwardCommand.isEnabled = true
        commandCenter.skipBackwardCommand.preferredIntervals = [5]
        commandCenter.skipBackwardCommand.addTarget { [weak self] event in
            guard let skipEvent = event as? MPSkipIntervalCommandEvent,
                  let currentTime = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? TimeInterval else {
                return .commandFailed
            }
            let newPosition = max(0, currentTime - skipEvent.interval)
            return (self?.onSeek?(newPosition) ?? false) ? .success : .commandFailed
        }
    }

    func disable() {
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = false
        commandCenter.pauseCommand.isEnabled = false
        commandCenter.changePlaybackPositionCommand.isEnabled = false
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.isEnabled = false
    }
}
