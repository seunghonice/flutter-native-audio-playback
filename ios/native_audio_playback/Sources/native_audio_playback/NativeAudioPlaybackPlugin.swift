import Flutter
import UIKit

public class NativeAudioPlaybackPlugin: NSObject, FlutterPlugin {
    private var audioPlayerManager: AudioPlayerManager?
    private var eventSink: FlutterEventSink?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let methodChannel = FlutterMethodChannel(
            name: "io.github.seunghonice.native_audio_playback/methods",
            binaryMessenger: registrar.messenger()
        )
        let eventChannel = FlutterEventChannel(
            name: "io.github.seunghonice.native_audio_playback/events",
            binaryMessenger: registrar.messenger()
        )

        let instance = NativeAudioPlaybackPlugin()
        registrar.addMethodCallDelegate(instance, channel: methodChannel)
        eventChannel.setStreamHandler(instance)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "init":
            initPlayer()
            result(nil)
        case "setUrl":
            guard let args = call.arguments as? [String: Any],
                  let url = args["url"] as? String else {
                result(FlutterError(code: "INVALID_ARGS", message: "URL is required", details: nil))
                return
            }
            let metadata = args["metadata"] as? [String: Any]
            setUrl(url, metadata: metadata, result: result)
        case "play":
            audioPlayerManager?.play()
            result(nil)
        case "pause":
            audioPlayerManager?.pause()
            result(nil)
        case "stop":
            audioPlayerManager?.stop()
            result(nil)
        case "seek":
            guard let args = call.arguments as? [String: Any],
                  let positionMs = args["positionMs"] as? Int else {
                result(FlutterError(code: "INVALID_ARGS", message: "Position is required", details: nil))
                return
            }
            audioPlayerManager?.seek(to: TimeInterval(positionMs) / 1000.0)
            result(nil)
        case "setSpeed":
            guard let args = call.arguments as? [String: Any],
                  let speed = args["speed"] as? Double else {
                result(FlutterError(code: "INVALID_ARGS", message: "Speed is required", details: nil))
                return
            }
            audioPlayerManager?.setSpeed(Float(speed))
            result(nil)
        // 플레이어 리소스만 해제. 매니저는 남겨 재사용할 수 있다.
        case "release":
            audioPlayerManager?.release()
            result(nil)
        // 완전 해제. 다시 쓰려면 init 부터 해야 한다.
        case "dispose":
            audioPlayerManager?.dispose()
            audioPlayerManager = nil
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func initPlayer() {
        audioPlayerManager = AudioPlayerManager { [weak self] event in
            self?.eventSink?(event)
        }
    }

    private func setUrl(_ url: String, metadata: [String: Any]?, result: @escaping FlutterResult) {
        guard let manager = audioPlayerManager else {
            result(FlutterError(code: "NOT_INITIALIZED", message: "Player not initialized", details: nil))
            return
        }

        let audioMetadata: AudioMetadataInfo?
        if let metadata = metadata {
            audioMetadata = AudioMetadataInfo(
                title: (metadata["title"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? "Unknown",
                artist: metadata["artist"] as? String,
                album: metadata["album"] as? String,
                artworkUrl: metadata["artworkUrl"] as? String,
                fallbackArtworkAsset: (metadata["fallbackArtworkAsset"] as? String).map {
                    FlutterDartProject.lookupKey(forAsset: $0)
                }
            )
        } else {
            audioMetadata = nil
        }

        manager.setUrl(url, metadata: audioMetadata) { success in
            if success {
                result(nil)
            } else {
                result(FlutterError(code: "LOAD_ERROR", message: "Failed to load audio", details: nil))
            }
        }
    }
}

extension NativeAudioPlaybackPlugin: FlutterStreamHandler {
    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        return nil
    }
}
