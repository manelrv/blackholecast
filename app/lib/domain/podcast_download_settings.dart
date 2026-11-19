/// Per-podcast download settings (product spec S10): automatic downloads of
/// new episodes and how many of them to keep.
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

/// Choices for how many automatic downloads a podcast keeps.
const keepLimitOptions = [1, 2, 3, 5, 10];

const defaultKeepLimit = 3;

/// Auto-download is off until the user turns it on for a podcast.
const defaultAutoDownload = false;

/// Device-local settings of one podcast (never synced).
class PodcastDownloadSettings {
  const PodcastDownloadSettings({
    this.autoDownload = defaultAutoDownload,
    this.keepLimit = defaultKeepLimit,
  });

  /// Whether new episodes of the podcast are downloaded automatically (while
  /// the app is open, Wi-Fi only).
  final bool autoDownload;

  /// Most automatic downloads kept; one of [keepLimitOptions]. Manual
  /// downloads never count and are never deleted by it.
  final int keepLimit;

  @override
  bool operator ==(Object other) =>
      other is PodcastDownloadSettings &&
      other.autoDownload == autoDownload &&
      other.keepLimit == keepLimit;

  @override
  int get hashCode => Object.hash(autoDownload, keepLimit);

  @override
  String toString() =>
      'PodcastDownloadSettings(autoDownload: $autoDownload, '
      'keepLimit: $keepLimit)';
}

abstract interface class PodcastDownloadSettingsRepository {
  /// The settings of the podcast with [feedUrl] (see `normalizeFeedUrl`): the
  /// defaults when nothing is stored; emits on listen and after every change.
  Stream<PodcastDownloadSettings> watch(Uri feedUrl);

  /// Turns automatic downloads on or off. Turning them on from off starts
  /// "from now": episodes the device saw before are never downloaded
  /// automatically (nothing retroactive). Turning them off keeps every
  /// download that exists.
  Future<void> setAutoDownload(Uri feedUrl, bool enabled);

  /// Throws [ArgumentError] when [limit] is not in [keepLimitOptions].
  Future<void> setKeepLimit(Uri feedUrl, int limit);
}
