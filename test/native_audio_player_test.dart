import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_audio_playback/native_audio_playback.dart';

const _methodChannel = MethodChannel(
  'io.github.seunghonice.native_audio_playback/methods',
);
const _eventChannel = EventChannel(
  'io.github.seunghonice.native_audio_playback/events',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final methodCalls = <MethodCall>[];

  setUp(() {
    methodCalls.clear();
    messenger.setMockMethodCallHandler(_methodChannel, (call) async {
      methodCalls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      _eventChannel,
      MockStreamHandler.inline(
        onListen: (_, events) {
          events.success({'type': 'position', 'positionMs': 1350});
          events.success({'type': 'duration', 'durationMs': 48200});
          events.success({'type': 'state', 'state': 'playing'});
          events.success({'type': 'error', 'message': 'network unavailable'});
        },
      ),
    );
  });

  test(
    'converts native playback events into public streams and state',
    () async {
      final player = NativeAudioPlayer.instance;
      final positions = <Duration>[];
      final durations = <Duration>[];
      final states = <PlaybackState>[];
      final errors = <String>[];
      final subscriptions = [
        player.positionStream.listen(positions.add),
        player.durationStream.listen(durations.add),
        player.playbackStateStream.listen(states.add),
        player.errorStream.listen(errors.add),
      ];
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      });

      await Future<void>.delayed(Duration.zero);

      expect(positions, [const Duration(milliseconds: 1350)]);
      expect(durations, [const Duration(milliseconds: 48200)]);
      expect(states, [PlaybackState.playing, PlaybackState.error]);
      expect(errors, ['network unavailable']);
      expect(player.position, const Duration(milliseconds: 1350));
      expect(player.duration, const Duration(milliseconds: 48200));
      expect(player.playbackState, PlaybackState.error);
      expect(player.lastErrorMessage, 'network unavailable');
    },
  );

  test(
    'initializes the native player with the optional Android channel id',
    () async {
      final player = NativeAudioPlayer.instance;

      await player.init(androidNotificationChannelId: 'sermon-playback');

      expect(methodCalls, [
        isA<MethodCall>()
            .having((call) => call.method, 'method', 'init')
            .having((call) => call.arguments, 'arguments', {
              'androidNotificationChannelId': 'sermon-playback',
            }),
      ]);
    },
  );

  test(
    'sends the audio URL and all supplied metadata to the native player',
    () async {
      final player = NativeAudioPlayer.instance;
      const metadata = AudioMetadata(
        title: 'Morning Reflection',
        artist: 'Community Radio',
        album: 'Daily Audio',
        artworkUrl: 'https://example.org/artwork.png',
        fallbackArtworkAsset: 'assets/audio-artwork.png',
      );

      await player.setUrl('https://example.org/audio.mp3', metadata: metadata);

      expect(methodCalls, [
        isA<MethodCall>()
            .having((call) => call.method, 'method', 'setUrl')
            .having((call) => call.arguments, 'arguments', {
              'url': 'https://example.org/audio.mp3',
              'metadata': {
                'title': 'Morning Reflection',
                'artist': 'Community Radio',
                'album': 'Daily Audio',
                'artworkUrl': 'https://example.org/artwork.png',
                'fallbackArtworkAsset': 'assets/audio-artwork.png',
              },
            }),
      ]);
    },
  );

  test(
    'maps playback controls and seek and speed arguments to native calls',
    () async {
      final player = NativeAudioPlayer.instance;

      await player.play();
      await player.pause();
      await player.seek(const Duration(milliseconds: 2375));
      await player.setSpeed(1.25);
      await player.stop();
      await player.releaseNativeResources();

      expect(methodCalls.map((call) => call.method).toList(), [
        'play',
        'pause',
        'seek',
        'setSpeed',
        'stop',
        'release',
      ]);
      expect(methodCalls[0].arguments, isNull);
      expect(methodCalls[1].arguments, isNull);
      expect(methodCalls[2].arguments, equals({'positionMs': 2375}));
      expect(methodCalls[3].arguments, equals({'speed': 1.25}));
      expect(methodCalls[4].arguments, isNull);
      expect(methodCalls[5].arguments, isNull);
    },
  );
}
