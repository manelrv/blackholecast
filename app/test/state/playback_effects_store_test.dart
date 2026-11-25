import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/settings_playback_effects.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The effects the user chose, kept on this device (listen-better, S2/S3;
/// not synced until T3d).
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<String?> stored(String key) async => (await (db.select(
    db.settings,
  )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  test('the keys are local only', () {
    expect(LocalSettings.trimLevel, 'trim_level');
    expect(LocalSettings.voiceBoost, 'voice_boost');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.trimLevel)));
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.voiceBoost)));
  });

  test('nothing stored: no effects, and nothing is written', () async {
    final store = await SettingsPlaybackEffects.load(db);
    expect(store.current, PlaybackEffects.none);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('a choice applies at once, persists by name and is announced', () async {
    final store = await SettingsPlaybackEffects.load(db);
    final seen = <PlaybackEffects>[];
    final sub = store.changes.listen(seen.add);
    addTearDown(sub.cancel);

    await store.setTrim(TrimLevel.medium);
    expect(store.current, const PlaybackEffects(trim: TrimLevel.medium));
    expect(await stored('trim_level'), 'medium');

    await store.setBoost(true);
    expect(
      store.current,
      const PlaybackEffects(trim: TrimLevel.medium, boost: true),
    );
    expect(await stored('voice_boost'), 'true');
    await pumpEventQueue();
    expect(seen, [
      const PlaybackEffects(trim: TrimLevel.medium),
      const PlaybackEffects(trim: TrimLevel.medium, boost: true),
    ]);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test(
    'a failed write rolls the choice back, announces it and throws',
    () async {
      final store = await SettingsPlaybackEffects.load(db);
      await store.setBoost(true);
      final seen = <PlaybackEffects>[];
      final sub = store.changes.listen(seen.add);
      addTearDown(sub.cancel);
      await db.close();

      await expectLater(store.setTrim(TrimLevel.strong), throwsA(anything));
      expect(store.current, const PlaybackEffects(boost: true));
      await pumpEventQueue();
      expect(seen, [
        const PlaybackEffects(trim: TrimLevel.strong, boost: true),
        const PlaybackEffects(boost: true),
      ]);

      await expectLater(store.setBoost(false), throwsA(anything));
      expect(store.current, const PlaybackEffects(boost: true));
    },
  );

  group('a failed older write', () {
    late List<Completer<void>> writes;
    late SettingsPlaybackEffects store;

    setUp(() {
      writes = [];
      store = SettingsPlaybackEffects(
        db,
        PlaybackEffects.none,
        write: (key, value) {
          final c = Completer<void>();
          writes.add(c);
          return c.future;
        },
      );
    });

    test('never overwrites a newer successful choice', () async {
      final seen = <PlaybackEffects>[];
      store.changes.listen(seen.add);
      final first = store.setTrim(TrimLevel.light);
      final second = store.setTrim(TrimLevel.strong);
      await pumpEventQueue();
      writes[1].complete();
      await second;
      writes[0].completeError(Exception('disk'));
      await expectLater(first, throwsA(anything));
      expect(store.current.trim, TrimLevel.strong);
      await pumpEventQueue();
      expect(seen.last.trim, TrimLevel.strong);
    });

    test('when the newer one fails too, the choice goes back to what is '
        'stored', () async {
      final first = store.setTrim(TrimLevel.light);
      final second = store.setTrim(TrimLevel.strong);
      await pumpEventQueue();
      writes[0].completeError(Exception('disk'));
      await expectLater(first, throwsA(anything));
      expect(store.current.trim, TrimLevel.strong);
      writes[1].completeError(Exception('disk'));
      await expectLater(second, throwsA(anything));
      expect(store.current.trim, TrimLevel.off);
    });
  });

  test('a choice that changes nothing is not announced', () async {
    final store = await SettingsPlaybackEffects.load(db);
    final seen = <PlaybackEffects>[];
    final sub = store.changes.listen(seen.add);
    addTearDown(sub.cancel);
    await store.setTrim(TrimLevel.off);
    await store.setBoost(false);
    await pumpEventQueue();
    expect(seen, isEmpty);
  });

  test('stored values are read again at the next start', () async {
    final first = await SettingsPlaybackEffects.load(db);
    await first.setTrim(TrimLevel.strong);
    await first.setBoost(true);
    final again = await SettingsPlaybackEffects.load(db);
    expect(
      again.current,
      const PlaybackEffects(trim: TrimLevel.strong, boost: true),
    );
    await first.setBoost(false);
    expect((await SettingsPlaybackEffects.load(db)).current.boost, isFalse);
  });

  test('unknown stored values read as off', () async {
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'trim_level', value: 'extreme'));
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'voice_boost', value: 'maybe'));
    expect(
      (await SettingsPlaybackEffects.load(db)).current,
      PlaybackEffects.none,
    );
  });

  test('InMemoryPlaybackEffects is a store too', () async {
    final store = InMemoryPlaybackEffects();
    await store.setTrim(TrimLevel.light);
    await store.setBoost(true);
    expect(
      store.current,
      const PlaybackEffects(trim: TrimLevel.light, boost: true),
    );
  });
}
