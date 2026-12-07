import 'dart:async';

import 'package:flutter/material.dart';
import 'package:native_audio_playback/native_audio_playback.dart';

const _sampleAudioUrl =
    'https://databrighten.com/files/samples/mp3/sample-30s.mp3';

void main() {
  runApp(const NativeAudioPlaybackExampleApp());
}

class NativeAudioPlaybackExampleApp extends StatelessWidget {
  const NativeAudioPlaybackExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Native Audio Playback',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: const AudioPlayerScreen(),
    );
  }
}

class AudioPlayerScreen extends StatefulWidget {
  const AudioPlayerScreen({super.key});

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  final NativeAudioPlayer _player = NativeAudioPlayer.instance;

  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<PlaybackState>? _playbackStateSubscription;
  StreamSubscription<String>? _errorSubscription;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  PlaybackState _playbackState = PlaybackState.idle;
  String? _errorMessage;
  bool _initialized = false;
  bool _hasSource = false;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _listenToPlayer();
    unawaited(_initializePlayer());
  }

  @override
  void dispose() {
    unawaited(_positionSubscription?.cancel());
    unawaited(_durationSubscription?.cancel());
    unawaited(_playbackStateSubscription?.cancel());
    unawaited(_errorSubscription?.cancel());
    super.dispose();
  }

  Future<void> _initializePlayer() async {
    try {
      await _player.init(
        androidNotificationChannelId: 'native-audio-playback-demo',
      );
      if (!mounted) return;
      setState(() {
        _initialized = true;
        _errorMessage = null;
      });
    } catch (error) {
      _showError(error);
    }
  }

  void _listenToPlayer() {
    _positionSubscription = _player.positionStream.listen((position) {
      if (!mounted) return;
      setState(() => _position = position);
    });
    _durationSubscription = _player.durationStream.listen((duration) {
      if (!mounted) return;
      setState(() => _duration = duration);
    });
    _playbackStateSubscription = _player.playbackStateStream.listen((state) {
      if (!mounted) return;
      setState(() => _playbackState = state);
    });
    _errorSubscription = _player.errorStream.listen((message) {
      if (!mounted) return;
      setState(() => _errorMessage = message);
    });
  }

  Future<void> _loadSample() async {
    await _player.setUrl(
      _sampleAudioUrl,
      metadata: const AudioMetadata(
        title: 'Generated Tone Sample',
        artist: 'DataBrighten',
        album: 'CC0 Audio Samples',
      ),
    );
    if (!mounted) return;
    setState(() {
      _hasSource = true;
      _position = Duration.zero;
    });
  }

  Future<void> _runAction(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      await action();
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    setState(() => _errorMessage = error.toString());
  }

  double get _progress {
    if (_duration.inMilliseconds <= 0) return 0;
    return (_position.inMilliseconds / _duration.inMilliseconds)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final canControl = _initialized && _hasSource && !_isBusy;
    final isPlaying = _playbackState == PlaybackState.playing;

    return Scaffold(
      appBar: AppBar(title: const Text('Native Audio Playback')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.graphic_eq, size: 64),
                const SizedBox(height: 20),
                Text(
                  'Generated Tone Sample',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  'A short CC0 sample streamed over HTTPS',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 24),
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 8),
                Text(
                  '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Text(
                  _initialized
                      ? 'Player: ${_playbackState.name}'
                      : 'Initializing native player…',
                  textAlign: TextAlign.center,
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _initialized && !_isBusy
                      ? () => unawaited(_runAction(_loadSample))
                      : null,
                  icon: const Icon(Icons.download),
                  label: Text(_hasSource ? 'Reload sample' : 'Load sample'),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  children: [
                    IconButton.filledTonal(
                      tooltip: isPlaying ? 'Pause' : 'Play',
                      onPressed: canControl
                          ? () => unawaited(
                              _runAction(
                                isPlaying ? _player.pause : _player.play,
                              ),
                            )
                          : null,
                      icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Stop',
                      onPressed: canControl
                          ? () => unawaited(_runAction(_player.stop))
                          : null,
                      icon: const Icon(Icons.stop),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}
