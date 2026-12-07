import 'dart:async';

import 'package:flutter/services.dart';

import 'audio_metadata.dart';
import 'audio_state.dart';

/// Singleton audio player with background playback and lock screen controls.
final class NativeAudioPlayer {
  NativeAudioPlayer._() {
    // onError 를 주지 않으면 채널 오류가 미처리 비동기 예외로 새어 크래시 리포팅만 오염된다.
    _eventChannel.receiveBroadcastStream().listen(
      _handleEvent,
      onError: (Object error) {
        _lastErrorMessage = error.toString();
        _errorController.add(_lastErrorMessage!);
        _updateState(PlaybackState.error);
      },
    );
  }

  static final NativeAudioPlayer instance = NativeAudioPlayer._();

  static const MethodChannel _methodChannel = MethodChannel(
    'io.github.seunghonice.native_audio_playback/methods',
  );
  static const EventChannel _eventChannel = EventChannel(
    'io.github.seunghonice.native_audio_playback/events',
  );

  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationController =
      StreamController<Duration>.broadcast();
  final StreamController<PlaybackState> _playbackStateController =
      StreamController<PlaybackState>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  PlaybackState _playbackState = PlaybackState.idle;
  double _speed = 1.0;

  /// Stream of current playback position.
  Stream<Duration> get positionStream => _positionController.stream;

  /// Stream of total audio duration.
  Stream<Duration> get durationStream => _durationController.stream;

  /// Stream of playback state changes.
  Stream<PlaybackState> get playbackStateStream =>
      _playbackStateController.stream;

  /// Stream of native error messages. Emitted alongside [PlaybackState.error].
  Stream<String> get errorStream => _errorController.stream;

  /// Message of the most recent error, if any.
  String? get lastErrorMessage => _lastErrorMessage;
  String? _lastErrorMessage;

  /// Current playback position.
  Duration get position => _position;

  /// Total audio duration.
  Duration get duration => _duration;

  /// Current playback state.
  PlaybackState get playbackState => _playbackState;

  /// Current playback speed.
  double get speed => _speed;

  /// Initializes the native player. Call this once during app startup.
  ///
  /// Supply [androidNotificationChannelId] to reuse an existing Android
  /// notification channel and its user-configured notification settings.
  Future<void> init({String? androidNotificationChannelId}) {
    return _initialization ??= _initialize(androidNotificationChannelId);
  }

  Future<void>? _initialization;

  Future<void> _initialize(String? androidNotificationChannelId) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'init',
        androidNotificationChannelId == null
            ? null
            : {'androidNotificationChannelId': androidNotificationChannelId},
      );
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  /// Set audio source URL with optional metadata for lock screen.
  Future<void> setUrl(String url, {AudioMetadata? metadata}) async {
    _updateState(PlaybackState.loading);
    await _methodChannel.invokeMethod<void>('setUrl', {
      'url': url,
      'metadata': metadata?.toMap(),
    });
  }

  /// Start or resume playback.
  Future<void> play() async {
    await _methodChannel.invokeMethod<void>('play');
  }

  /// Pause playback.
  Future<void> pause() async {
    await _methodChannel.invokeMethod<void>('pause');
  }

  /// Stop playback.
  Future<void> stop() async {
    await _methodChannel.invokeMethod<void>('stop');
  }

  /// 네이티브 플레이어 리소스(ExoPlayer/AVPlayer)만 해제한다.
  ///
  /// 이후 [setUrl] 을 부르면 네이티브가 플레이어를 다시 만들므로 재사용할 수 있다.
  /// [dispose] 와 달리 Dart 스트림과 네이티브 서비스 바인딩을 유지한다.
  Future<void> releaseNativeResources() async {
    await _methodChannel.invokeMethod<void>('release');
    _updateState(PlaybackState.idle);
    _position = Duration.zero;
    _duration = Duration.zero;
    _speed = 1.0;
  }

  /// Seek to a specific position.
  Future<void> seek(Duration position) async {
    await _methodChannel.invokeMethod<void>('seek', {
      'positionMs': position.inMilliseconds,
    });
  }

  /// Set playback speed (0.5 ~ 2.0).
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await _methodChannel.invokeMethod<void>('setSpeed', {'speed': speed});
  }

  /// 완전 해제. **싱글턴이므로 한 번 부르면 이 프로세스에서 다시 쓸 수 없다.**
  /// Dart 스트림까지 닫으므로 재사용하려면 [releaseNativeResources] 를 쓴다.
  Future<void> dispose() async {
    await _methodChannel.invokeMethod<void>('dispose');
    await _positionController.close();
    await _durationController.close();
    await _playbackStateController.close();
    await _errorController.close();
  }

  void _handleEvent(dynamic event) {
    if (event is! Map) return;

    final type = event['type'] as String?;
    switch (type) {
      case 'position':
        final ms = event['positionMs'] as int? ?? 0;
        _position = Duration(milliseconds: ms);
        _positionController.add(_position);
      case 'duration':
        final ms = event['durationMs'] as int? ?? 0;
        _duration = Duration(milliseconds: ms);
        _durationController.add(_duration);
      case 'state':
        final stateName = event['state'] as String? ?? 'idle';
        _updateState(_parseState(stateName));
      case 'error':
        _lastErrorMessage = event['message'] as String?;
        if (_lastErrorMessage != null) _errorController.add(_lastErrorMessage!);
        _updateState(PlaybackState.error);
    }
  }

  void _updateState(PlaybackState state) {
    _playbackState = state;
    _playbackStateController.add(state);
  }

  PlaybackState _parseState(String name) {
    return switch (name) {
      'idle' => PlaybackState.idle,
      'loading' => PlaybackState.loading,
      'ready' => PlaybackState.ready,
      'playing' => PlaybackState.playing,
      'paused' => PlaybackState.paused,
      'completed' => PlaybackState.completed,
      'error' => PlaybackState.error,
      _ => PlaybackState.idle,
    };
  }
}
