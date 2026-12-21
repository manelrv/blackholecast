import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/data/local_files/import_folder_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  group('the settings row', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('the key is a device preference, never synced', () {
      expect(LocalSettings.myFilesImportFolder, 'my_files_import_folder');
      expect(
        SyncedSettings.keys,
        isNot(contains(LocalSettings.myFilesImportFolder)),
      );
    });

    test('nothing stored reads as null', () async {
      expect(await SettingsImportFolderStore(db).read(), isNull);
    });

    test('the last folder written reads back, in one settings row', () async {
      final store = SettingsImportFolderStore(db);
      await store.write('/a/one');
      await store.write('/b/two');
      expect(await store.read(), '/b/two');
      final rows = await db.select(db.settings).get();
      expect(rows.single.key, 'my_files_import_folder');
    });
  });

  test('it is neither exported nor queued for sync', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    await SettingsImportFolderStore(d.db).write('/Users/me/Private/Music');

    final docs = await buildExportDocuments(d.db, syncEpoch);

    expect(docs.toString(), isNot(contains('/Users/me/Private/Music')));
    expect(docs.toString(), isNot(contains('my_files_import_folder')));
    expect(await d.outbox(), isEmpty);
  });
}
