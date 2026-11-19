/// Automatic downloads of new episodes (product spec S11).
library;

/// How recent an episode must be to be downloaded automatically: published
/// within this window before now (an undated one: first seen within it).
const autoDownloadWindow = Duration(days: 14);

/// Downloads the new episodes of the podcasts with auto-download on, while
/// the app is open, and keeps their downloads within the keep limit.
abstract interface class AutoDownloader {
  /// Looks for new episodes now and enqueues the ones that qualify (Wi-Fi
  /// only, through the download manager's normal path). A call during a run
  /// shares it and makes it look once more, so what was stored meanwhile is
  /// seen. Never throws for one podcast's problem.
  Future<void> run();

  Future<void> dispose();
}
