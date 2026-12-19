import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/data/local_files/auto_delete_store.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  group('the settings rows', () {
    late AppDatabase db;
    late SettingsAutoDeleteStore store;
    Future<void> put(String row, String value) => db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion(key: Value(row), value: Value(value)),
        );
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      store = SettingsAutoDeleteStore(db);
    });
    tearDown(() => db.close());

    test('the keys are device preferences, never synced', () {
      expect(LocalSettings.myFilesAutoDelete, 'my_files_auto_delete');
      expect(
        LocalSettings.myFilesAutoDeleteMarks,
        'my_files_auto_delete_marks',
      );
      expect(
        SyncedSettings.keys,
        isNot(contains(LocalSettings.myFilesAutoDelete)),
      );
      expect(
        SyncedSettings.keys,
        isNot(contains(LocalSettings.myFilesAutoDeleteMarks)),
      );
    });

    test('nothing stored reads as Never and Never, no marks', () async {
      expect(await store.readSettings(), const AutoDeleteSettings());
      expect(await store.readMarks(), const AutoDeleteMarks());
      expect(await db.select(db.settings).get(), isEmpty);
    });

    test('every choice reads back', () async {
      for (final p in PlayedFilesRule.values) {
        for (final u in UnplayedFilesRule.values) {
          await store.writeSettings(AutoDeleteSettings(played: p, unplayed: u));
          final read = await store.readSettings();
          expect(read.played, p);
          expect(read.unplayed, u);
        }
      }
    });

    test('an unreadable or unknown value reads as Never', () async {
      Future<void> put(String key, String value) => db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion(key: Value(key), value: Value(value)),
          );
      await put(LocalSettings.myFilesAutoDelete, 'not json');
      expect(await store.readSettings(), const AutoDeleteSettings());
      await put(
        LocalSettings.myFilesAutoDelete,
        '{"played":"whenever","unplayed":"after7"}',
      );
      expect(await store.readSettings(), const AutoDeleteSettings());
      await put(
        LocalSettings.myFilesAutoDelete,
        '{"played":"afterOneDay","unplayed":42}',
      );
      final read = await store.readSettings();
      expect(read.played, PlayedFilesRule.afterOneDay);
      expect(read.unplayed, UnplayedFilesRule.never);
    });

    test('marks read back as UTC instants and keeps as a set', () async {
      final at = DateTime.utc(2026, 12, 19, 12, 0, 0, 500);
      await store.updateMarks(
        (m) => AutoDeleteMarks(warned: {'a': at}, kept: {'b'}),
      );
      final read = await store.readMarks();
      expect(read.warned, {'a': at});
      expect(read.warned['a']!.isUtc, isTrue);
      expect(read.kept, {'b'});
    });

    test('a warning entry that is not a number is dropped: its window just '
        'restarts', () async {
      await put(
        LocalSettings.myFilesAutoDeleteMarks,
        '{"warned":{"a":"x","b":5},"kept":["k"]}',
      );
      final read = await store.readMarks();
      expect(read.corrupt, isFalse);
      expect(read.warned.keys, ['b']);
      expect(read.kept, {'k'});
    });

    for (final broken in [
      '][ ',
      '[]',
      '{"kept":true}',
      '{"kept":[1,"k"]}',
      '{"warned":{}}',
      '{"warned":{},"kept":null}',
      '{}',
      '{"warned":[]}',
      '{"warned":"x"}',
    ]) {
      test('a marks row that cannot be read as a whole is corrupt, not empty: '
          '$broken', () async {
        await put(LocalSettings.myFilesAutoDeleteMarks, broken);
        final read = await store.readMarks();
        expect(read.corrupt, isTrue);
        expect(read.kept, isEmpty);
        expect(read.warned, isEmpty);
      });

      test('and is never overwritten, whatever is asked: $broken', () async {
        await put(LocalSettings.myFilesAutoDeleteMarks, broken);
        await store.updateMarks(
          (m) =>
              AutoDeleteMarks(kept: {'x'}, warned: {'y': DateTime.utc(2026)}),
        );
        final rows =
            await (db.select(db.settings)..where(
                  (r) => r.key.equals(LocalSettings.myFilesAutoDeleteMarks),
                ))
                .get();
        expect(rows.single.value, broken);
      });
    }

    test('no marks row is clean while both settings are Never, corrupt '
        'while one is on (the Keeps may be what is missing)', () async {
      expect((await store.readMarks()).corrupt, isFalse);
      await put(
        LocalSettings.myFilesAutoDelete,
        encodeAutoDeleteSettings(
          const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
        ),
      );
      expect((await store.readMarks()).corrupt, isTrue);
      await store.updateMarks((m) => AutoDeleteMarks(kept: {'x'}));
      expect(
        (await db.select(db.settings).get()).map((r) => r.key),
        isNot(contains(LocalSettings.myFilesAutoDeleteMarks)),
        reason: 'nothing is written over a row that may have held Keeps',
      );
    });

    test('turning a setting on writes a clean marks row in the same step; '
        'one that is already there is left alone', () async {
      await store.writeSettings(
        const AutoDeleteSettings(unplayed: UnplayedFilesRule.afterNinetyDays),
      );
      var marks = await store.readMarks();
      expect(marks.corrupt, isFalse);
      expect(marks.kept, isEmpty);
      await store.updateMarks((m) => AutoDeleteMarks(kept: {'k'}));
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.afterOneDay),
      );
      marks = await store.readMarks();
      expect(marks.kept, {'k'});
    });

    test('turning a setting to Never writes no marks row', () async {
      await store.writeSettings(const AutoDeleteSettings());
      expect(
        (await db.select(db.settings).get()).map((r) => r.key),
        isNot(contains(LocalSettings.myFilesAutoDeleteMarks)),
      );
    });

    test('the first clean row writes the sentinel with it', () async {
      Future<List<String>> keys() async =>
          (await db.select(db.settings).get()).map((r) => r.key).toList();
      expect(
        await keys(),
        isNot(contains(LocalSettings.myFilesAutoDeleteMarksExisted)),
      );
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      );
      expect(
        await keys(),
        contains(LocalSettings.myFilesAutoDeleteMarksExisted),
      );
      expect(
        SyncedSettings.keys,
        isNot(contains(LocalSettings.myFilesAutoDeleteMarksExisted)),
      );
    });

    test('a lost marks row is not recreated by changing a setting: it stays '
        'paused until Reset, even with both settings Never', () async {
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      );
      await store.updateMarks((m) => AutoDeleteMarks(kept: {'k'}));
      await (db.delete(
        db.settings,
      )..where((r) => r.key.equals(LocalSettings.myFilesAutoDeleteMarks))).go();
      expect((await store.readMarks()).corrupt, isTrue);

      await store.writeSettings(
        const AutoDeleteSettings(unplayed: UnplayedFilesRule.afterNinetyDays),
      );
      expect((await store.readMarks()).corrupt, isTrue);
      await store.updateMarks((m) => AutoDeleteMarks(kept: {'x'}));
      expect((await store.readMarks()).corrupt, isTrue);
      await store.writeSettings(const AutoDeleteSettings());
      expect((await store.readMarks()).corrupt, isTrue);

      await store.resetMarks({'a'});
      final marks = await store.readMarks();
      expect(marks.corrupt, isFalse);
      expect(marks.kept, {'a'});
    });

    test('a corrupt row stays when a setting is turned on', () async {
      await put(LocalSettings.myFilesAutoDeleteMarks, '{broken');
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      );
      expect((await store.readMarks()).corrupt, isTrue);
    });

    test('resetMarks replaces anything, even a corrupt row, by a clean one '
        'that keeps the ids it is given', () async {
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      );
      await put(LocalSettings.myFilesAutoDeleteMarks, '{broken');
      await store.resetMarks({'a', 'b'});
      final marks = await store.readMarks();
      expect(marks.corrupt, isFalse);
      expect(marks.kept, {'a', 'b'});
      expect(marks.warned, isEmpty);
    });

    test(
      'the marks watch follows a row that turns corrupt and a reset',
      () async {
        await store.writeSettings(
          const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
        );
        final seen = <bool>[];
        final sub = store.watchMarks().listen((m) => seen.add(m.corrupt));
        await pumpEventQueue();
        await put(LocalSettings.myFilesAutoDeleteMarks, '{broken');
        await pumpEventQueue();
        await store.resetMarks({});
        await pumpEventQueue();
        await sub.cancel();
        expect(seen, [false, true, false]);
      },
    );

    test('a stored time keeps its microseconds', () async {
      final at = DateTime.utc(2026, 12, 19, 12, 0, 0, 500, 750);
      await store.updateMarks((m) => AutoDeleteMarks(warned: {'a': at}));
      expect((await store.readMarks()).warned['a'], at);
    });

    test('updateMarks changes the stored marks in one step, and writes '
        'nothing when they do not change', () async {
      await store.updateMarks((m) => AutoDeleteMarks(kept: {'k'}));
      await store.updateMarks(
        (m) => AutoDeleteMarks(warned: {'a': DateTime.utc(2026)}, kept: m.kept),
      );
      expect((await store.readMarks()).kept, {'k'});
      expect((await store.readMarks()).warned.keys, ['a']);
      final before = (await db.select(db.settings).get()).length;
      await store.updateMarks((m) => m);
      expect((await db.select(db.settings).get()).length, before);
    });

    test('the watches emit the current value, then each change', () async {
      final settings = <AutoDeleteSettings>[];
      final sub = store.watchSettings().listen(settings.add);
      await pumpEventQueue();
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      );
      await pumpEventQueue();
      await sub.cancel();
      expect(settings.first, const AutoDeleteSettings());
      expect(settings.last.played, PlayedFilesRule.whenFinished);
    });
  });

  test('neither row is exported or queued for sync', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    final store = SettingsAutoDeleteStore(d.db);
    await store.writeSettings(
      const AutoDeleteSettings(
        played: PlayedFilesRule.afterSevenDays,
        unplayed: UnplayedFilesRule.afterNinetyDays,
      ),
    );
    await store.updateMarks(
      (m) => AutoDeleteMarks(
        warned: {'secretfileid': DateTime.utc(2026, 12, 19)},
        kept: {'keptfileid'},
      ),
    );

    final docs = (await buildExportDocuments(d.db, syncEpoch)).toString();

    expect(docs, isNot(contains('my_files_auto_delete')));
    expect(docs, isNot(contains('afterSevenDays')));
    expect(docs, isNot(contains('secretfileid')));
    expect(docs, isNot(contains('keptfileid')));
    expect(await d.outbox(), isEmpty);
  });
}
