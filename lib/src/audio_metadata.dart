/// Metadata for audio displayed on lock screen and Control Center.
final class AudioMetadata {
  const AudioMetadata({
    required this.title,
    this.artist,
    this.album,
    this.artworkUrl,
    this.fallbackArtworkAsset,
  });

  /// The title of the audio track.
  final String title;

  /// The artist or speaker name.
  final String? artist;

  /// The album or series name.
  final String? album;

  /// URL for the artwork image.
  final String? artworkUrl;

  /// Flutter asset path used while remote artwork is unavailable.
  final String? fallbackArtworkAsset;

  Map<String, dynamic> toMap() {
    return {
      'title': title,
      'artist': artist,
      'album': album,
      'artworkUrl': artworkUrl,
      'fallbackArtworkAsset': fallbackArtworkAsset,
    };
  }
}
