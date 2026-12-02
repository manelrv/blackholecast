import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/transcription/transcription_speed_store.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late SettingsTranscriptionSpeedStore store;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = SettingsTranscriptionSpeedStore(db);
  });
  tearDown(() => db.close());

  test('no factor until a sample is recorded', () async {
    expect(await store.factorOf(TranscriptionModelId.standard), isNull);
    expect(await store.watch().first, isEmpty);
  });

  test('the first sample is stored; later ones blend with weight 0.3, per '
      'model', () async {
    expect(await store.record(TranscriptionModelId.standard, 1.5), 1.5);
    expect(
      await store.record(TranscriptionModelId.standard, 2.5),
      closeTo(1.8, 1e-9),
    );
    expect(await store.record(TranscriptionModelId.best, 4), 4);
    expect(
      await store.factorOf(TranscriptionModelId.standard),
      closeTo(1.8, 1e-9),
    );
    expect(await store.factorOf(TranscriptionModelId.best), 4);
    // A new instance over the same database reads it back.
    expect(
      await SettingsTranscriptionSpeedStore(db)
          .factorOf(TranscriptionModelId.standard),
      closeTo(1.8, 1e-9),
    );
  });

  test('watch emits the map on every change', () async {
    final seen = <Map<TranscriptionModelId, double>>[];
    final sub = store.watch().listen(seen.add);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await store.record(TranscriptionModelId.standard, 1.5);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sub.cancel();
    expect(seen.first, isEmpty);
    expect(seen.last, {TranscriptionModelId.standard: 1.5});
  });

  test(
    'samples that are not a positive finite number change nothing',
    () async {
      await store.record(TranscriptionModelId.standard, 1.5);
      for (final bad in [0.0, -1.0, double.nan, double.infinity]) {
        await store.record(TranscriptionModelId.standard, bad);
      }
      expect(await store.factorOf(TranscriptionModelId.standard), 1.5);
    },
  );

  test('a corrupt stored value reads as no factor', () async {
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: '${LocalSettings.transcriptionSpeedPrefix}standard',
            value: 'fast',
          ),
        );
    expect(await store.factorOf(TranscriptionModelId.standard), isNull);
    expect(await store.watch().first, isEmpty);
  });

  test('device-local: never synced, no outbox row', () async {
    await store.record(TranscriptionModelId.standard, 1.5);
    expect(
      SyncedSettings.keys.where(
        (k) => k.startsWith(LocalSettings.transcriptionSpeedPrefix),
      ),
      isEmpty,
    );
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });
}
