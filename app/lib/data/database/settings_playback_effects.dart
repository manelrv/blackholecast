import 'dart:async';

import '../../domain/playback_effects.dart';
import 'app_database.dart';
import 'sync_keys.dart';

/// The silence trimming level and voice boost the user chose, in the local
/// `settings` table under [LocalSettings.trimLevel] and
/// [LocalSettings.voiceBoost] (not in `SyncedSettings.keys`: never synced).
///
/// Like the appearance, only this class writes the keys, so the value is
/// read once at start-up and kept in memory; changes are announced here.
class SettingsPlaybackEffects implements PlaybackEffectsStore {
  SettingsPlaybackEffects(this._db, this._current);

  /// Reads the stored choice once (bootstrap, before the first play).
  static Future<SettingsPlaybackEffects> load(AppDatabase db) async {
    Future<String?> read(String key) async => (await (db.select(
      db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;
    final trim = await read(LocalSettings.trimLevel);
    final boost = await read(LocalSettings.voiceBoost);
    return SettingsPlaybackEffects(
      db,
      PlaybackEffects(
        trim: TrimLevel.values.firstWhere(
          (level) => level.name == trim,
          orElse: () => TrimLevel.off,
        ),
        boost: boost == 'true',
      ),
    );
  }

  final AppDatabase _db;
  PlaybackEffects _current;
  final _changes = StreamController<PlaybackEffects>.broadcast();

  @override
  PlaybackEffects get current => _current;

  @override
  Stream<PlaybackEffects> get changes => _changes.stream;

  @override
  Future<void> setTrim(TrimLevel level) =>
      _store(_current.copyWith(trim: level));

  @override
  Future<void> setBoost(bool enabled) =>
      _store(_current.copyWith(boost: enabled));

  /// Applies [next] at once and persists what changed. When a write fails
  /// the field goes back to its previous value (announced like any change) and
  /// the error reaches the caller.
  Future<void> _store(PlaybackEffects next) async {
    final previous = _current;
    if (next == previous) return;
    _current = next;
    _changes.add(next);
    if (next.trim != previous.trim) {
      try {
        await _write(LocalSettings.trimLevel, next.trim.name);
      } catch (_) {
        _rollback(_current.copyWith(trim: previous.trim));
        rethrow;
      }
    }
    if (next.boost != previous.boost) {
      try {
        await _write(LocalSettings.voiceBoost, next.boost.toString());
      } catch (_) {
        _rollback(_current.copyWith(boost: previous.boost));
        rethrow;
      }
    }
  }

  void _rollback(PlaybackEffects value) {
    if (value == _current) return;
    _current = value;
    _changes.add(value);
  }

  Future<void> _write(String key, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));
}
