import 'dart:convert';

import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../drift/default/generated/schema.dart';
import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

const folderId = 'abcdef01-2345-4678-8123-012345678901';
const listId = 'bcdef012-3456-4789-8123-012345678901';
const feedKey = 'https://example.test/feed';

/// A level 6 device that stored a smart list without its `folders` filter
/// refreshes it at the unchanged stamp during the level 7 full pull.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  for (final interrupted in [false, true]) {
    test(
      'level 7 replay refreshes the folders of a smart list at the old v13 stamp (interrupted=$interrupted)',
      () async {
        final server = FakeSyncServer(pageSize: 1, clock: () => syncEpoch);
        final verifier = SchemaVerifier(GeneratedHelper());
        final old = await verifier.schemaAt(13);
        final stamp = syncEpoch.toIso8601String();
        final plain = const SmartListDefinition().toJson();
        old.rawDatabase.execute(
          'INSERT INTO settings (key, value) VALUES (?,?), (?,?)',
          [SyncKeys.historyPulled, '6', SyncKeys.cursor, '500'],
        );
        old.rawDatabase.execute(
          'INSERT INTO smart_lists (id,name,colour,definition_json,removed,updated_at,device_id) '
          'VALUES (?,?,?,?,?,?,?)',
          [
            listId,
            'Seeded',
            'sky',
            jsonEncode(plain),
            0,
            stamp,
            'other-device',
          ],
        );
        final d = SyncDevice(server, executor: old.newConnection());
        server.seedFolder('u1', id: folderId, updatedAt: ms(d.now));
        server.seedSmartList(
          'u1',
          id: listId,
          updatedAt: ms(d.now),
          definition: {
            ...plain,
            'folders': [folderId],
          },
        );
        server.seedPodcastFolder(
          'u1',
          feedUrl: feedKey,
          folderId: folderId,
          updatedAt: ms(d.now),
        );
        expect((await d.smartLists.get(listId))!.definition.folders, isEmpty);
        if (interrupted) {
          var calls = 0;
          server.onRequest = (_) async {
            if (++calls == 2) {
              throw const SyncException(SyncFailureKind.network);
            }
          };
          await expectLater(d.sync(), throwsA(isA<SyncException>()));
          expect(
            await d.setting(SyncKeys.historyPulled),
            SyncKeys.fullPullLevel,
          );
          expect(await d.setting(SyncKeys.fullPullInProgress), '1');
          server.onRequest = null;
        }
        await d.sync();
        expect(server.requests.first['cursor'], isNull);
        expect(await d.setting(SyncKeys.fullPullInProgress), isNull);
        expect(await d.folders.watchMemberships().first, {feedKey: folderId});
        expect(await d.outbox(), isEmpty);
        await d.sync();
        expect(server.requests.last['cursor'], isNotNull);
        expect((await d.smartLists.get(listId))!.definition.folders, [
          folderId,
        ]);
      },
    );
  }
}
