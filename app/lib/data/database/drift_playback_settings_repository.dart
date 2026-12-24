import 'package:drift/drift.dart';

import '../../domain/episode_list.dart';
import '../../domain/playback_settings.dart';
import 'app_database.dart';
import 'sync_keys.dart';

/// [PlaybackSettingsRepository] over the `settings` key/value table.
class DriftPlaybackSettingsRepository implements PlaybackSettingsRepository {
  DriftPlaybackSettingsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  static const speedKey = 'playback_speed';
  static const skipBackKey = 'skip_back_seconds';
  static const skipForwardKey = 'skip_forward_seconds';
  static const autoplayQueueKey = 'autoplay_queue';
  static const continueWithPodcastKey = 'continue_with_podcast';
  static const headsetButtonsKey = 'headset_buttons';
  static const allowMobileDataKey = 'allow_mobile_data';
  static const notifyNewEpisodesKey = 'notify_new_episodes';
  static const deleteAfterListeningKey = 'delete_after_listening';
  static const sleepFadeSecondsKey = 'sleep_fade_seconds';
  static const defaultEpisodeSortKey = SyncedSettings.defaultEpisodeSort;
  static const _keys = [
    speedKey,
    skipBackKey,
    skipForwardKey,
    autoplayQueueKey,
    continueWithPodcastKey,
    headsetButtonsKey,
    allowMobileDataKey,
    notifyNewEpisodesKey,
    deleteAfterListeningKey,
    defaultEpisodeSortKey,
    LocalSettings.podcastSort,
    sleepFadeSecondsKey,
  ];

  @override
  Stream<PlaybackSettings> watch() {
    final query = _db.select(_db.settings)..where((s) => s.key.isIn(_keys));
    return query
        .watch()
        .map((rows) => _parse({for (final r in rows) r.key: r.value}))
        .distinct();
  }

  static PlaybackSettings _parse(Map<String, String> values) {
    return PlaybackSettings(
      speed: _speed(values[speedKey]),
      skipBack: _skip(values[skipBackKey], skipBackOptions, defaultSkipBack),
      skipForward: _skip(
        values[skipForwardKey],
        skipForwardOptions,
        defaultSkipForward,
      ),
      autoplayQueue: _bool(values[autoplayQueueKey], defaultAutoplayQueue),
      continueWithPodcast: _bool(
        values[continueWithPodcastKey],
        defaultContinueWithPodcast,
      ),
      headsetButtons:
          HeadsetButtonsMode.values.asNameMap()[values[headsetButtonsKey]] ??
          defaultHeadsetButtons,
      allowMobileData: _bool(
        values[allowMobileDataKey],
        defaultAllowMobileData,
      ),
      notifyNewEpisodes: _bool(
        values[notifyNewEpisodesKey],
        defaultNotifyNewEpisodes,
      ),
      deleteAfterListening: _bool(
        values[deleteAfterListeningKey],
        defaultDeleteAfterListening,
      ),
      // The order chosen since D45, else the one the listener had chosen
      // before (the old device-only key, left in place), else newest first.
      defaultEpisodeSort:
          parseEpisodeSort(values[defaultEpisodeSortKey]) ??
          parseEpisodeSort(values[LocalSettings.podcastSort]) ??
          EpisodeSort.newest,
      sleepFadeSeconds: _skip(
        values[sleepFadeSecondsKey],
        sleepFadeOptions,
        defaultSleepFadeSeconds,
      ),
    );
  }

  static bool _bool(String? raw, bool fallback) => switch (raw) {
    'true' => true,
    'false' => false,
    _ => fallback,
  };

  static double _speed(String? raw) {
    final value = raw == null ? null : double.tryParse(raw);
    if (value == null || !value.isFinite) return defaultSpeed;
    final normalized = normalizeSpeed(value);
    return (normalized - value).abs() < 1e-9 ? normalized : defaultSpeed;
  }

  static int _skip(String? raw, List<int> options, int fallback) {
    final value = raw == null ? null : int.tryParse(raw);
    return value != null && options.contains(value) ? value : fallback;
  }

  /// Writes [value] under [key] like the setters below, for a setting that
  /// has its own owner (the last station).
  Future<void> put(String key, String value) => _put(key, value);

  /// Writes [value]. A synced setting (D14) is also stamped (corrected clock,
  /// this installation) and recorded in the sync outbox, in the same
  /// transaction; the device-local ones are only stored.
  Future<void> _put(String key, String value) async {
    if (!SyncedSettings.syncedKeys.contains(key)) {
      await _db
          .into(_db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion(key: Value(key), value: Value(value)),
          );
      return;
    }
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final stamped = await (_db.select(
        _db.settingStamps,
      )..where((s) => s.key.equals(key))).getSingleOrNull();
      final now = await _db.allocateStamp(_clock(), after: stamped?.updatedAt);
      await _db
          .into(_db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion(key: Value(key), value: Value(value)),
          );
      await _db
          .into(_db.settingStamps)
          .insertOnConflictUpdate(
            SettingStampsCompanion.insert(
              key: key,
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.setting, key);
    });
  }

  @override
  Future<void> setSpeed(double speed) =>
      _put(speedKey, normalizeSpeed(speed).toString());

  @override
  Future<void> setSkipBack(int seconds) async {
    if (!skipBackOptions.contains(seconds)) {
      throw ArgumentError.value(seconds, 'seconds', 'not a skip back option');
    }
    await _put(skipBackKey, '$seconds');
  }

  @override
  Future<void> setSkipForward(int seconds) async {
    if (!skipForwardOptions.contains(seconds)) {
      throw ArgumentError.value(
        seconds,
        'seconds',
        'not a skip forward option',
      );
    }
    await _put(skipForwardKey, '$seconds');
  }

  @override
  Future<void> setAutoplayQueue(bool autoplay) =>
      _put(autoplayQueueKey, '$autoplay');

  @override
  Future<void> setContinueWithPodcast(bool value) =>
      _put(continueWithPodcastKey, '$value');

  @override
  Future<void> setHeadsetButtons(HeadsetButtonsMode mode) =>
      _put(headsetButtonsKey, mode.name);

  @override
  Future<void> setAllowMobileData(bool allow) =>
      _put(allowMobileDataKey, '$allow');

  @override
  Future<void> setNotifyNewEpisodes(bool notify) =>
      _put(notifyNewEpisodesKey, '$notify');

  @override
  Future<void> setDeleteAfterListening(bool delete) =>
      _put(deleteAfterListeningKey, '$delete');

  @override
  Future<void> setDefaultEpisodeSort(EpisodeSort sort) =>
      _put(defaultEpisodeSortKey, sort.name);

  @override
  Future<void> setSleepFadeSeconds(int seconds) async {
    if (!sleepFadeOptions.contains(seconds)) {
      throw ArgumentError.value(seconds, 'seconds', 'not a sleep fade option');
    }
    await _put(sleepFadeSecondsKey, '$seconds');
  }
}
