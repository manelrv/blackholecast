import 'package:drift/drift.dart';

import '../../domain/podcast_download_settings.dart';
import '../../domain/podcast_repository.dart';
import 'app_database.dart';

/// [PodcastDownloadSettingsRepository] on the `podcast_download_settings`
/// table. Device-local: nothing here is stamped for sync, and a row is not
/// tied to the podcast row, so it survives unsubscribing.
class DriftPodcastDownloadSettingsRepository
    implements PodcastDownloadSettingsRepository {
  DriftPodcastDownloadSettingsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  @override
  Stream<PodcastDownloadSettings> watch(Uri feedUrl) {
    final key = _key(feedUrl);
    final query = _db.select(_db.podcastDownloadSettings)
      ..where((s) => s.feedUrl.equals(key));
    return query
        .watchSingleOrNull()
        .map(
          (row) => row == null
              ? const PodcastDownloadSettings()
              : PodcastDownloadSettings(
                  autoDownload: row.autoDownload,
                  keepLimit: keepLimitOptions.contains(row.keepLimit)
                      ? row.keepLimit
                      : defaultKeepLimit,
                ),
        )
        .distinct();
  }

  @override
  Future<void> setAutoDownload(Uri feedUrl, bool enabled) {
    final key = _key(feedUrl);
    return _db.transaction(() async {
      final row = await (_db.select(
        _db.podcastDownloadSettings,
      )..where((s) => s.feedUrl.equals(key))).getSingleOrNull();
      if ((row?.autoDownload ?? false) == enabled) return;
      // Every switch bumps the generation; each turn-on restarts "from now"
      // (nothing retroactive), also for episodes seen while it was off.
      final generation = (row?.generation ?? 0) + 1;
      final enabledAt = enabled ? _clock().toUtc() : row?.enabledAt;
      if (row == null) {
        await _db
            .into(_db.podcastDownloadSettings)
            .insert(
              PodcastDownloadSettingsCompanion.insert(
                feedUrl: key,
                autoDownload: Value(enabled),
                enabledAt: Value(enabledAt),
                generation: Value(generation),
              ),
            );
      } else {
        await (_db.update(
          _db.podcastDownloadSettings,
        )..where((s) => s.feedUrl.equals(key))).write(
          PodcastDownloadSettingsCompanion(
            autoDownload: Value(enabled),
            enabledAt: Value(enabledAt),
            generation: Value(generation),
          ),
        );
      }
    });
  }

  @override
  Future<void> setKeepLimit(Uri feedUrl, int limit) async {
    if (!keepLimitOptions.contains(limit)) {
      throw ArgumentError.value(limit, 'limit', 'not a keep limit option');
    }
    await _db
        .into(_db.podcastDownloadSettings)
        .insert(
          PodcastDownloadSettingsCompanion.insert(
            feedUrl: _key(feedUrl),
            keepLimit: Value(limit),
          ),
          onConflict: DoUpdate(
            (old) => PodcastDownloadSettingsCompanion(keepLimit: Value(limit)),
          ),
        );
  }
}
