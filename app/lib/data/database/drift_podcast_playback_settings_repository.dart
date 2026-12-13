import 'package:drift/drift.dart';

import '../../domain/episode_list.dart';
import '../../domain/playback_effects.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../domain/podcast_repository.dart';
import 'app_database.dart';
import 'change_watch.dart';
import 'sync_keys.dart';

/// [PodcastPlaybackSettingsRepository] on the `podcast_playback_settings`
/// table (S10). Synced (S18): every write stamps the row (corrected clock,
/// this installation) and records it in the sync outbox, in the same
/// transaction. A row is not tied to the podcast row, so it survives
/// unsubscribing like an episode state.
class DriftPodcastPlaybackSettingsRepository
    implements PodcastPlaybackSettingsRepository {
  DriftPodcastPlaybackSettingsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  /// The settings of the podcast, with its episode order (its own table and
  /// stamp, D45); emits when either changes.
  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) {
    final key = _key(feedUrl);
    return _db
        .watchChanges('podcast_playback_settings_changed', {
          _db.podcastPlaybackSettings,
          _db.podcastEpisodeSorts,
        })
        .asyncMap((_) async {
          final row = await (_db.select(
            _db.podcastPlaybackSettings,
          )..where((s) => s.feedUrl.equals(key))).getSingleOrNull();
          final sort = await (_db.select(
            _db.podcastEpisodeSorts,
          )..where((s) => s.feedUrl.equals(key))).getSingleOrNull();
          final episodeSort = parseEpisodeSort(sort?.sort);
          return row == null
              ? PodcastPlaybackSettings(episodeSort: episodeSort)
              : PodcastPlaybackSettings(
                  speed: _speed(row.speed),
                  skipIntroSeconds: _skip(row.skipIntroSeconds),
                  skipOutroSeconds: _skip(row.skipOutroSeconds),
                  trimLevel: trimLevelOf(row.trimLevel),
                  voiceBoost: row.voiceBoost,
                  skipSponsorChapters: row.skipSponsorChapters,
                  autoTranscribe: autoTranscribeOf(row.autoTranscribe),
                  episodeSort: episodeSort,
                );
        })
        .distinct();
  }

  /// A stored speed that is not a valid one reads as "use the global speed".
  static double? _speed(double? raw) {
    if (raw == null || !raw.isFinite) return null;
    final normalized = normalizeSpeed(raw);
    return (normalized - raw).abs() < 1e-9 ? normalized : null;
  }

  /// The level named [raw]; null (follow global) for null or an unknown name.
  static TrimLevel? trimLevelOf(String? raw) {
    for (final level in TrimLevel.values) {
      if (level.name == raw) return level;
    }
    return null;
  }

  /// The choice named [raw]; null (follow the general setting) for null or an
  /// unknown name.
  static AutoTranscribe? autoTranscribeOf(String? raw) {
    for (final choice in AutoTranscribe.values) {
      if (choice.name == raw) return choice;
    }
    return null;
  }

  static int _skip(int raw) => isSkipSeconds(raw) ? raw : 0;

  /// Writes the changed fields of the row of [feedUrl] (the others keep
  /// their values), stamps it and queues it, in one transaction.
  Future<void> _write(
    Uri feedUrl,
    PodcastPlaybackSettingsCompanion Function(DateTime at, String deviceId)
    change,
  ) async {
    final key = _key(feedUrl);
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final stored = await (_db.select(
        _db.podcastPlaybackSettings,
      )..where((s) => s.feedUrl.equals(key))).getSingleOrNull();
      final at = await _db.allocateStamp(_clock(), after: stored?.updatedAt);
      final changed = change(at, deviceId);
      final updated = await (_db.update(
        _db.podcastPlaybackSettings,
      )..where((s) => s.feedUrl.equals(key))).write(changed);
      if (updated == 0) {
        await _db
            .into(_db.podcastPlaybackSettings)
            .insert(
              changed.copyWith(
                feedUrl: Value(key),
                updatedAt: Value(at),
                deviceId: Value(deviceId),
              ),
            );
      }
      await _db.enqueueSync(SyncKind.podcastSettings, key);
    });
  }

  @override
  Future<void> setSpeed(Uri feedUrl, double? speed) {
    final value = speed == null ? null : normalizeSpeed(speed);
    return _write(
      feedUrl,
      (at, deviceId) => PodcastPlaybackSettingsCompanion(
        speed: Value(value),
        updatedAt: Value(at),
        deviceId: Value(deviceId),
      ),
    );
  }

  @override
  Future<void> setSkipIntro(Uri feedUrl, int seconds) async {
    _checkSkip(seconds);
    await _write(
      feedUrl,
      (at, deviceId) => PodcastPlaybackSettingsCompanion(
        skipIntroSeconds: Value(seconds),
        updatedAt: Value(at),
        deviceId: Value(deviceId),
      ),
    );
  }

  @override
  Future<void> setSkipOutro(Uri feedUrl, int seconds) async {
    _checkSkip(seconds);
    await _write(
      feedUrl,
      (at, deviceId) => PodcastPlaybackSettingsCompanion(
        skipOutroSeconds: Value(seconds),
        updatedAt: Value(at),
        deviceId: Value(deviceId),
      ),
    );
  }

  @override
  Future<void> setTrimLevel(Uri feedUrl, TrimLevel? level) => _write(
    feedUrl,
    (at, deviceId) => PodcastPlaybackSettingsCompanion(
      trimLevel: Value(level?.name),
      updatedAt: Value(at),
      deviceId: Value(deviceId),
    ),
  );

  @override
  Future<void> setVoiceBoost(Uri feedUrl, bool? enabled) => _write(
    feedUrl,
    (at, deviceId) => PodcastPlaybackSettingsCompanion(
      voiceBoost: Value(enabled),
      updatedAt: Value(at),
      deviceId: Value(deviceId),
    ),
  );

  @override
  Future<void> setSkipSponsorChapters(Uri feedUrl, bool? enabled) => _write(
    feedUrl,
    (at, deviceId) => PodcastPlaybackSettingsCompanion(
      skipSponsorChapters: Value(enabled),
      updatedAt: Value(at),
      deviceId: Value(deviceId),
    ),
  );

  @override
  Future<void> setAutoTranscribe(Uri feedUrl, AutoTranscribe? choice) => _write(
    feedUrl,
    (at, deviceId) => PodcastPlaybackSettingsCompanion(
      autoTranscribe: Value(choice?.name),
      updatedAt: Value(at),
      deviceId: Value(deviceId),
    ),
  );

  /// Writes the order in its own table with its own stamp and queues the
  /// `episode_sort` item; the podcast's other settings and their stamp are not
  /// touched, so a device that does not know the order cannot erase it.
  @override
  Future<void> setEpisodeSort(Uri feedUrl, EpisodeSort? sort) async {
    final key = _key(feedUrl);
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final stored = await (_db.select(
        _db.podcastEpisodeSorts,
      )..where((s) => s.feedUrl.equals(key))).getSingleOrNull();
      final at = await _db.allocateStamp(_clock(), after: stored?.updatedAt);
      await _db
          .into(_db.podcastEpisodeSorts)
          .insertOnConflictUpdate(
            PodcastEpisodeSortsCompanion.insert(
              feedUrl: key,
              sort: Value(sort?.name),
              updatedAt: at,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.episodeSort, key);
    });
  }

  static void _checkSkip(int seconds) {
    if (!isSkipSeconds(seconds)) {
      throw ArgumentError.value(seconds, 'seconds', 'not a skip option');
    }
  }
}
