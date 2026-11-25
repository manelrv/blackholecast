import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `smart_list` item kind (S3): whole-item last-writer-wins, a tombstone
/// on delete, the definition read leniently and sent strictly.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  const id = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  Future<SmartList> make(SyncDevice d, [String name = 'Morning']) =>
      d.smartLists.create(
        name: name,
        colour: SmartListColour.sage,
        definition: const SmartListDefinition(limit: 10),
      );

  Future<void> insertRaw(
    SyncDevice d, {
    required String id,
    String name = 'Raw',
    String colour = 'sky',
    String? definitionJson,
    bool removed = false,
    DateTime? updatedAt,
    String deviceId = 'dev-x',
  }) async {
    await d.db
        .into(d.db.smartLists)
        .insert(
          SmartListsCompanion.insert(
            id: id,
            name: name,
            colour: colour,
            definitionJson:
                definitionJson ??
                jsonEncode(const SmartListDefinition().toJson()),
            removed: Value(removed),
            updatedAt: updatedAt ?? DateTime.utc(2026, 5, 1),
            deviceId: deviceId,
          ),
        );
    await d.db.enqueueSync(SyncKind.smartList, id);
  }

  test('the full pull level is 4', () {
    expect(SyncKeys.fullPullLevel, '4');
  });

  test('a device at the level-3 full pull pulls everything once more and '
      'sees a list it missed', () async {
    await a.sync();
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('3')));
    final list = await make(b);
    await b.sync();
    await a.db.delete(a.db.smartLists).go();
    await a.db.delete(a.db.syncOutbox).go();

    final before = server.requests.length;
    await a.sync();

    expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
    expect(await a.smartLists.get(list.id), isNotNull);
    expect(await a.setting(SyncKeys.historyPulled), '4');
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });

  test(
    'a list created on A shows on B, unchanged, and is not queued there',
    () async {
      final list = await make(a);
      await a.sync();
      await b.sync();
      expect(await b.smartLists.get(list.id), list);
      expect(
        [for (final l in await b.smartLists.watchAll().first) l.id],
        [list.id],
      );
      expect(await b.outbox(), isEmpty);
      expect(await a.outbox(), isEmpty);
    },
  );

  test('the item sent is the strict wire shape', () async {
    final list = await make(a);
    await a.sync();
    final sent = server.smartList('u1', list.id)!;
    expect(sent['name'], 'Morning');
    expect(sent['colour'], 'sage');
    expect(sent['removed'], isFalse);
    expect(sent['device_id'], await a.db.deviceId());
    expect((sent['definition']! as Map).keys, hasLength(14));
    expect((sent['definition']! as Map)['limit'], 10);
    expect((sent['definition']! as Map)['podcasts'], isNull);
    expect((sent['definition']! as Map)['states'], ['unplayed', 'in_progress']);
  });

  test('an edit wins by stamp: the later one on either device', () async {
    final list = await make(a);
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    b.now = b.now.add(const Duration(minutes: 2));
    await a.smartLists.update(list.copyWith(name: 'From A'));
    await b.smartLists.update(list.copyWith(name: 'From B'));
    // The older edit syncs last: it still loses.
    await b.sync();
    await a.sync();
    await b.sync();
    expect((await a.smartLists.get(list.id))!.name, 'From B');
    expect((await b.smartLists.get(list.id))!.name, 'From B');
    expect(server.smartList('u1', list.id)!['name'], 'From B');
  });

  test(
    'a whole item wins: the other device\'s fields are replaced together',
    () async {
      final list = await make(a);
      await a.sync();
      await b.sync();
      a.now = a.now.add(const Duration(minutes: 1));
      await a.smartLists.update(
        list.copyWith(
          colour: SmartListColour.rose,
          definition: const SmartListDefinition(
            sort: SmartListSort.oldest,
            includeWords: ['x'],
          ),
        ),
      );
      await a.sync();
      await b.sync();
      final back = (await b.smartLists.get(list.id))!;
      expect(back.colour, SmartListColour.rose);
      expect(back.definition.sort, SmartListSort.oldest);
      expect(back.definition.includeWords, ['x']);
      expect(back.definition.limit, isNull);
    },
  );

  test('a delete is a tombstone that reaches the other device', () async {
    final list = await make(a);
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    await a.smartLists.delete(list.id);
    await a.sync();
    expect(server.smartList('u1', list.id)!['removed'], isTrue);
    expect(
      (server.smartList('u1', list.id)!['definition']! as Map).keys,
      hasLength(14),
      reason: 'a tombstone carries the full definition',
    );
    await b.sync();
    expect(await b.smartLists.get(list.id), isNull);
    expect(await b.smartLists.watchAll().first, isEmpty);
    final row = await b.db.select(b.db.smartLists).getSingle();
    expect(row.removed, isTrue);
    expect(await b.outbox(), isEmpty);
  });

  test('an older edit never revives a tombstone', () async {
    final list = await make(a);
    await a.sync();
    await b.sync();
    b.now = b.now.add(const Duration(minutes: 1));
    await b.smartLists.update(list.copyWith(name: 'Edited'));
    a.now = a.now.add(const Duration(minutes: 2));
    await a.smartLists.delete(list.id);
    await a.sync();
    await b.sync();
    expect(await b.smartLists.get(list.id), isNull);
    await a.sync();
    expect(await a.smartLists.get(list.id), isNull);
  });

  test(
    'the account-bind snapshot sends every list, deleted ones too',
    () async {
      final live = await make(a, 'Live');
      final gone = await make(a, 'Gone');
      await a.smartLists.delete(gone.id);
      await a.db.delete(a.db.syncOutbox).go();
      await a.engine.reset();
      await a.sync();
      expect(server.smartList('u1', live.id)!['removed'], isFalse);
      expect(server.smartList('u1', gone.id)!['removed'], isTrue);
      expect(await a.outbox(), isEmpty);
    },
  );

  test('lists the server would refuse are never sent and do not block the '
      'others', () async {
    final bad =
        <String, ({String name, String colour, String? json, String id})>{
          'name': (name: 'x' * 81, colour: 'sky', json: null, id: _uuid(1)),
          'blank': (name: '   ', colour: 'sky', json: null, id: _uuid(2)),
          'colour': (name: 'ok', colour: 'amber', json: null, id: _uuid(3)),
          'id': (name: 'ok', colour: 'sky', json: null, id: 'NOT-A-UUID'),
          'limit': (
            name: 'ok',
            colour: 'sky',
            json: jsonEncode(const SmartListDefinition(limit: 0).toJson()),
            id: _uuid(4),
          ),
          'url': (
            name: 'ok',
            colour: 'sky',
            json: jsonEncode(
              const SmartListDefinition(podcasts: ['ftp://x/y']).toJson(),
            ),
            id: _uuid(5),
          ),
          'keep': (
            name: 'ok',
            colour: 'sky',
            json: jsonEncode(
              const SmartListDefinition(autoDownload: true).toJson(),
            ),
            id: _uuid(6),
          ),
          'unreadable': (
            name: 'ok',
            colour: 'sky',
            json: '{nope',
            id: _uuid(7),
          ),
        };
    for (final e in bad.values) {
      await insertRaw(
        a,
        id: e.id,
        name: e.name,
        colour: e.colour,
        definitionJson: e.json,
      );
    }
    // Also a bad device id and a negative stamp.
    await insertRaw(a, id: _uuid(8), deviceId: '');
    await insertRaw(a, id: _uuid(9), updatedAt: DateTime.utc(1969, 12, 31));
    final good = await make(a, 'Good');

    await a.sync();

    expect(server.smartList('u1', good.id), isNotNull);
    for (final e in bad.values) {
      expect(server.smartList('u1', e.id), isNull, reason: e.id);
    }
    expect(server.smartList('u1', _uuid(8)), isNull);
    expect(server.smartList('u1', _uuid(9)), isNull);
    expect(await a.outbox(), isEmpty, reason: 'dropped, not stuck');
    // The next run sends nothing new and still works.
    await a.sync();
    expect(await a.outbox(), isEmpty);
  });

  test('a definition with a key this build does not know applies, and the '
      'key is ignored', () async {
    server.seedSmartList(
      'u1',
      id: id,
      name: 'From the future',
      colour: 'violet',
      definition: {
        ...const SmartListDefinition(
          limit: 5,
          sort: SmartListSort.shortest,
        ).toJson(),
        'new_filter': {'x': 1},
      },
      updatedAt: ms(syncEpoch),
    );
    await a.sync();
    final list = (await a.smartLists.get(id))!;
    expect(list.name, 'From the future');
    expect(list.colour, SmartListColour.violet);
    expect(list.definition.limit, 5);
    expect(list.definition.sort, SmartListSort.shortest);
    final stored = await a.db.select(a.db.smartLists).getSingle();
    expect(jsonDecode(stored.definitionJson), isNot(contains('new_filter')));
    expect(await a.outbox(), isEmpty);
  });

  test(
    'an item this build cannot read is dropped and its siblings apply',
    () async {
      server.seedSmartList(
        'u1',
        id: id,
        colour: 'amber',
        definition: const SmartListDefinition().toJson(),
        updatedAt: ms(syncEpoch),
      );
      server.seedSmartList(
        'u1',
        id: _uuid(2),
        name: 'Readable',
        definition: const SmartListDefinition().toJson(),
        updatedAt: ms(syncEpoch),
      );
      server.seedSmartList(
        'u1',
        id: _uuid(3),
        definition: {...const SmartListDefinition().toJson(), 'sort': 'random'},
        updatedAt: ms(syncEpoch),
      );
      await a.sync();
      expect(
        [for (final l in await a.smartLists.watchAll().first) l.name],
        ['Readable'],
      );
    },
  );

  test('a remote item with values outside the limits is ignored', () async {
    server.seedSmartList(
      'u1',
      id: id,
      definition: {...const SmartListDefinition().toJson(), 'limit': 0},
      updatedAt: ms(syncEpoch),
    );
    await a.sync();
    expect(await a.db.select(a.db.smartLists).get(), isEmpty);
    expect(await a.outbox(), isEmpty);
  });

  test(
    'a pulled item that loses to a newer local one changes nothing',
    () async {
      final list = await make(a);
      server.seedSmartList(
        'u1',
        id: list.id,
        name: 'Older remote',
        definition: const SmartListDefinition().toJson(),
        updatedAt: ms(syncEpoch) - 1000,
      );
      await a.sync();
      expect((await a.smartLists.get(list.id))!.name, 'Morning');
      expect(server.smartList('u1', list.id)!['name'], 'Morning');
    },
  );

  test('a response from a server without the kind has no key', () async {
    final response = decodeSyncResponse({
      'cursor': '0',
      'server_time': 1,
      'more': false,
      'changes': {
        'subscriptions': [],
        'episode_states': [],
        'queue': null,
        'settings': [],
      },
    });
    expect(response.changes.smartList, isNull);
  });
}

String _uuid(int n) =>
    '3f2504e0-4f89-41d3-9a0c-${n.toString().padLeft(12, '0')}';
