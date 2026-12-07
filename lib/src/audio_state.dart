/// Represents the current state of audio playback.
enum PlaybackState {
  /// Initial state before loading any audio.
  idle,

  /// Audio source is being loaded/buffered.
  loading,

  /// Audio is ready to play.
  ready,

  /// Audio is currently playing.
  playing,

  /// Audio is paused.
  paused,

  /// Playback has completed.
  completed,

  /// An error occurred during playback.
  error,
}
