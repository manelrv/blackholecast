import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/transcription/model_preferences.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('standard until the user chooses', () async {
    final prefs = SettingsTranscriptionModelPreferences(db);
    expect(await prefs.watchDefault().first, TranscriptionModelId.standard);
  });

  test('the choice persists and is device-local', () async {
    final prefs = SettingsTranscriptionModelPreferences(db);
    final seen = <TranscriptionModelId>[];
    final sub = prefs.watchDefault().listen(seen.add);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await prefs.setDefault(TranscriptionModelId.best);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sub.cancel();
    expect(seen, [TranscriptionModelId.standard, TranscriptionModelId.best]);

    // A new instance over the same database reads it back.
    expect(
      await SettingsTranscriptionModelPreferences(db).watchDefault().first,
      TranscriptionModelId.best,
    );
    expect(
      SyncedSettings.keys,
      isNot(contains(LocalSettings.transcriptionModel)),
    );
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('an unknown stored value reads as standard', () async {
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion(
            key: const Value(LocalSettings.transcriptionModel),
            value: const Value('huge'),
          ),
        );
    expect(
      await SettingsTranscriptionModelPreferences(db).watchDefault().first,
      TranscriptionModelId.standard,
    );
  });
}
