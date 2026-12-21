import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/data/local_files/watched_folder_store.dart';
import 'package:blackholecast/domain/watched_folder.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

const _tree = WatchedFolder(uri: 'content://tree/Music', name: 'Music');

void main() {
  group('the settings rows', () {
    late AppDatabase db;
    late SettingsWatchedFolderStore store;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      store = SettingsWatchedFolderStore(db);
    });
    tearDown(() => db.close());

    test('the keys are device preferences, never synced', () {
      for (final key in [
        LocalSettings.watchedFolder,
        LocalSettings.watchedFolderImported,
        LocalSettings.watchedFolderProblem,
      ]) {
        expect(SyncedSettings.keys, isNot(contains(key)));
      }
    });

    test(
      'nothing stored reads as no folder, no problem, nothing imported',
      () async {
        expect(await store.read(), isNull);
        expect(await store.readProblem(), isNull);
        expect(await store.imported(_tree.uri), isEmpty);
      },
    );

    test('the folder reads back and null forgets it', () async {
      await store.write(_tree);
      expect(await store.read(), _tree);
      await store.write(null);
      expect(await store.read(), isNull);
    });

    test('the problem reads back and null clears it', () async {
      await store.writeProblem(WatchedFolderProblem.revoked);
      expect(await store.readProblem(), WatchedFolderProblem.revoked);
      await store.writeProblem(null);
      expect(await store.readProblem(), isNull);
    });

    test(
      'imported documents are remembered per folder and accumulate',
      () async {
        await store.markImported(_tree.uri, {'a': 10});
        await store.markImported(_tree.uri, {'b': 20});
        await store.markImported('content://tree/Other', {'a': 30});
        expect(await store.imported(_tree.uri), {'a': 10, 'b': 20});
        expect(await store.imported('content://tree/Other'), {'a': 30});
      },
    );

    test(
      'concurrent writers of one folder never overwrite each other',
      () async {
        await Future.wait([
          for (var i = 0; i < 25; i++)
            store.markImported(_tree.uri, {'d$i': i}),
          store.markImported('content://tree/Other', {'x': 1}),
        ]);
        expect((await store.imported(_tree.uri)).length, 25);
        expect(await store.imported('content://tree/Other'), {'x': 1});
      },
    );

    test(
      'a write inside a failing transaction is rolled back with it',
      () async {
        await store.markImported(_tree.uri, {'a': 1});
        await expectLater(
          db.transaction(() async {
            await store.markImported(_tree.uri, {'b': 2});
            throw StateError('boom');
          }),
          throwsA(isA<StateError>()),
        );
        expect(await store.imported(_tree.uri), {'a': 1});
      },
    );

    test('unreadable stored values read as the empty defaults', () async {
      for (final key in [
        LocalSettings.watchedFolder,
        LocalSettings.watchedFolderImported,
        LocalSettings.watchedFolderProblem,
      ]) {
        await db
            .into(db.settings)
            .insertOnConflictUpdate(
              SettingsCompanion.insert(key: key, value: '{not json'),
            );
      }
      expect(await store.read(), isNull);
      expect(await store.readProblem(), isNull);
      expect(await store.imported(_tree.uri), isEmpty);
      // And writing over them works.
      await store.markImported(_tree.uri, {'a': 1});
      expect(await store.imported(_tree.uri), {'a': 1});
    });
  });

  test('it is neither exported nor queued for sync', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    final store = SettingsWatchedFolderStore(d.db);
    await store.write(
      const WatchedFolder(uri: 'content://tree/Private', name: 'Private'),
    );
    await store.markImported('content://tree/Private', {'doc-secret': 1});
    await store.writeProblem(WatchedFolderProblem.missing);

    final docs = (await buildExportDocuments(d.db, syncEpoch)).toString();

    expect(docs, isNot(contains('content://tree/Private')));
    expect(docs, isNot(contains('doc-secret')));
    expect(docs, isNot(contains('watched_folder')));
    expect(await d.outbox(), isEmpty);
  });
}
