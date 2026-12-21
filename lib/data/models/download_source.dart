/// Who asked for a download. Stored on the downloaded-items row so the
/// auto-download delete-after-watched rule never removes a manual download.
enum DownloadSource {
  manual,
  auto,

  /// Keep watching offline: mirrors the server's Continue Watching and Next
  /// Up rows, and is removed once its item leaves them.
  watching;

  /// Downloads an automatic rule owns, which it may delete again.
  bool get isAutomatic => this != manual;

  static DownloadSource fromName(String? name) => switch (name) {
    'auto' => auto,
    'watching' => watching,
    _ => manual,
  };
}
