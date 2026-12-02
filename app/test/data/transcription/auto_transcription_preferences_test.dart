import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/transcription/auto_transcription_preferences.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  final t0 = DateTime.utc(2026, 12, 2, 9);

  test('off by default', () async {
    final prefs = SettingsAutoTranscriptionPreferences(db);
    final setting = await prefs.watch().first;
    expect(setting.enabled, isFalse);
    expect(setting.enabledAt, isNull);
  });

  test(
    'turning on stamps enabledAt; turning off clears it; device-local',
    () async {
      var now = t0;
      final prefs = SettingsAutoTranscriptionPreferences(db, clock: () => now);
      await prefs.setEnabled(true);
      var setting = await prefs.watch().first;
      expect(setting.enabled, isTrue);
      expect(setting.enabledAt, t0);

      // A new instance over the same database reads it back.
      expect(
        (await SettingsAutoTranscriptionPreferences(
          db,
        ).watch().first).enabledAt,
        t0,
      );

      // Turning on again while on keeps the first stamp.
      now = t0.add(const Duration(days: 1));
      await prefs.setEnabled(true);
      expect((await prefs.watch().first).enabledAt, t0);

      await prefs.setEnabled(false);
      setting = await prefs.watch().first;
      expect(setting.enabled, isFalse);

      // Off then on again restamps: older episodes stay skipped.
      await prefs.setEnabled(true);
      expect((await prefs.watch().first).enabledAt, now);

      expect(
        SyncedSettings.keys,
        isNot(contains(LocalSettings.autoTranscription)),
      );
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    },
  );

  test('an unreadable stored value reads as off', () async {
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: LocalSettings.autoTranscription,
            value: 'garbage',
          ),
        );
    expect(
      (await SettingsAutoTranscriptionPreferences(db).watch().first).enabled,
      isFalse,
    );
  });
}
