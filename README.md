# Native Audio Playback

A Flutter plugin for background audio playback and system media controls on Android and iOS. Playback runs in the native platform player; the package has no runtime dependency on another Flutter plugin.

## Install

The release candidate can be used directly from Git:

```yaml
dependencies:
  native_audio_playback:
    git:
      url: https://github.com/seunghonice/flutter-native-audio-playback.git
      ref: v0.1.0-rc.1
```

The `example/player/` app instead uses a local path dependency on this repository. Install this release from Git. The source is available under the [MIT License](LICENSE).

## Example

The example loads a short CC0 tone over HTTPS, then exposes load, play, pause, and stop controls. It includes Android and iOS runner projects and has no third-party Flutter plugin dependencies. A quick-start is in [`example/README.md`](example/README.md).

```sh
cd example/player
fvm flutter pub get
fvm flutter run
```

The sample is a 30-second tone generated and released under CC0 by [DataBrighten](https://databrighten.com/sample-files/mp3/). The example streams it directly from `https://databrighten.com/files/samples/mp3/sample-30s.mp3`; it does not bundle media or artwork.

## iOS dependency integration

The plugin provides both Swift Package Manager and CocoaPods manifests. Flutter 3.44 and later uses SwiftPM by default, while older Flutter versions that support the feature can enable it in the project configuration. The example enables SwiftPM explicitly in `example/player/pubspec.yaml`.

### Swift Package Manager

From the repository root:

```sh
cd example/player
fvm flutter clean
rm -rf ios/Pods ios/Podfile.lock ios/.symlinks ios/Flutter/ephemeral
fvm flutter pub get
fvm flutter run -d ios
```

For Flutter versions before 3.44 that support the SwiftPM feature, set `flutter.config.enable-swift-package-manager` to `true` in `example/player/pubspec.yaml`. On Flutter 3.44 and later, SwiftPM is enabled by default.

### CocoaPods using the local podspec

Set `flutter.config.enable-swift-package-manager` to `false` in `example/player/pubspec.yaml`, then run:

```sh
cd example/player
fvm flutter clean
rm -rf ios/Pods ios/Podfile.lock ios/.symlinks ios/Flutter/ephemeral
fvm flutter pub get
fvm flutter run -d ios
```

Flutter resolves the plugin from the local path dependency and installs its iOS podspec through the example's generated Podfile. This path is useful for checking the CocoaPods manifest independently of the Swift package manifest.

## Android

The example's Android runner includes Internet access for the remote sample. Flutter resolves the plugin's Android module from the same local path dependency.

```sh
cd example/player
fvm flutter pub get
fvm flutter run -d android
```

## API

```dart
import 'package:native_audio_playback/native_audio_playback.dart';

final player = NativeAudioPlayer.instance;

await player.init(androidNotificationChannelId: 'audio-playback');
await player.setUrl(
  'https://example.org/audio.mp3',
  metadata: const AudioMetadata(
    title: 'Morning Reflection',
    artist: 'Community Radio',
    album: 'Daily Audio',
  ),
);
await player.play();
```

The player also exposes `pause`, `stop`, `seek`, `setSpeed`, and `releaseNativeResources`, along with position, duration, playback-state, and error streams. `releaseNativeResources` releases the native player while keeping the singleton streams available for a later `setUrl` call.
