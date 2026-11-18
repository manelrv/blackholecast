import 'dart:math';

import 'package:drift/drift.dart';

import 'tables.dart';

part 'app_database.g.dart';

/// The device database: source of truth for library and listening state.
@DriftDatabase(tables: [Podcasts, Episodes, EpisodeStates, Settings])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  static const deviceIdKey = 'device_id';

  Future<String>? _deviceId;

  @override
  int get schemaVersion => 1;

  /// Random 128-bit id (32 hex digits) of this installation, created on the
  /// first call and kept in `settings`. Stamped on every local change.
  Future<String> deviceId() => _deviceId ??= _loadOrCreateDeviceId();

  Future<String> _loadOrCreateDeviceId() async {
    final random = Random.secure();
    final fresh = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    return transaction(() async {
      await into(settings).insert(
        SettingsCompanion.insert(key: deviceIdKey, value: fresh),
        mode: InsertMode.insertOrIgnore,
      );
      final row = await (select(
        settings,
      )..where((s) => s.key.equals(deviceIdKey))).getSingle();
      return row.value;
    });
  }
}
