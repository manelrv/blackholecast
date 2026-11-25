import 'dart:async';

import 'package:flutter/foundation.dart';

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
  SettingsPlaybackEffects(
    this._db,
    this._current, {
    @visibleForTesting Future<void> Function(String key, String value)? write,
  }) : _stored = _current,
       _writer = write;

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

  /// What the database holds (the last write that succeeded, per field).
  PlaybackEffects _stored;
  final Future<void> Function(String key, String value)? _writer;

  /// Numbers each write of a field; a failed write rolls the choice back only
  /// while no newer write of that field has started.
  var _trimWrites = 0;
  var _boostWrites = 0;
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
  /// the field goes back to what the database holds (announced like any
  /// change) and the error reaches the caller. A failed write that a newer
  /// choice of the same field has overtaken changes nothing: the newer choice
  /// owns the value.
  Future<void> _store(PlaybackEffects next) async {
    final previous = _current;
    if (next == previous) return;
    _current = next;
    _changes.add(next);
    if (next.trim != previous.trim) {
      final mine = ++_trimWrites;
      try {
        await _write(LocalSettings.trimLevel, next.trim.name);
        _stored = _stored.copyWith(trim: next.trim);
      } catch (_) {
        if (mine == _trimWrites) {
          _rollback(_current.copyWith(trim: _stored.trim));
        }
        rethrow;
      }
    }
    if (next.boost != previous.boost) {
      final mine = ++_boostWrites;
      try {
        await _write(LocalSettings.voiceBoost, next.boost.toString());
        _stored = _stored.copyWith(boost: next.boost);
      } catch (_) {
        if (mine == _boostWrites) {
          _rollback(_current.copyWith(boost: _stored.boost));
        }
        rethrow;
      }
    }
  }

  void _rollback(PlaybackEffects value) {
    if (value == _current) return;
    _current = value;
    _changes.add(value);
  }

  Future<void> _write(String key, String value) =>
      _writer?.call(key, value) ??
      _db
          .into(_db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(key: key, value: value),
          );
}
