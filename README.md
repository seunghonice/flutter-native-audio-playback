# Native Audio Playback

A Flutter plugin for background audio playback and system media controls on Android and iOS. Playback runs in the native platform player; the package has no runtime dependency on another Flutter plugin.

## Install

Add the package from pub.dev:

```yaml
dependencies:
  native_audio_playback: ^0.1.0
```

Then run:

```sh
flutter pub get
```

The source is available under the [MIT License](LICENSE).

## Requirements

- Flutter 3.41.0 or later and Dart 3.11.0 or later.
- Android minSdk 21 or later and a host Android build configured for Java 17.
- iOS 15.0 or later. Enable the **Audio, AirPlay, and Picture in Picture** background mode in the host app if playback must continue in the background.

On Flutter 3.44 and later, iOS uses Swift Package Manager by default. Earlier supported Flutter versions can use CocoaPods, or opt in to Swift Package Manager where supported. The plugin ships both iOS manifests.

## Example

The example loads a short CC0 tone over HTTPS, then exposes load, play, pause, and stop controls. It includes Android and iOS runner projects and has no third-party Flutter plugin dependencies. A quick-start is in [`example/README.md`](example/README.md).

```sh
cd example/player
fvm flutter pub get
fvm flutter run
```

The sample is a 30-second tone generated and released under CC0 by [DataBrighten](https://databrighten.com/sample-files/mp3/). The example streams it directly from `https://databrighten.com/files/samples/mp3/sample-30s.mp3`; it does not bundle media or artwork.

## iOS dependency integration

The plugin provides both Swift Package Manager and CocoaPods manifests. The example enables SwiftPM explicitly in `example/player/pubspec.yaml`.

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

## Publishing (maintainers)

The first version of a package must be published from the command line. From the clean `main` commit prepared for release, inspect the package contents and publish it:

```sh
flutter pub publish --dry-run
flutter pub publish
```

After the initial version is on pub.dev, configure GitHub Actions automated publishing on the package's pub.dev Admin page for this repository, using the tag pattern `v{{version}}`. Do not add a long-lived pub.dev credential to GitHub. The workflow uses GitHub OIDC for later uploads.

For each later release, update `pubspec.yaml` and this changelog, merge the release commit into `develop`, then merge `develop` into `main` with a merge commit. Push a stable `vMAJOR.MINOR.PATCH` tag for that exact `main` merge commit. The workflow checks the tag against current `origin/main`, verifies its second parent is in `origin/develop`, and requires the tag, package version, and changelog heading to agree. It skips an upload only when pub.dev has the exact version and archive bytes match the tagged source. It creates the GitHub Release from that changelog section after the archive is available; an existing release must already have matching notes.
