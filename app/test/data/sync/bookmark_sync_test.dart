import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:blackholecast/domain/bookmark.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `bookmark` item kind (S4): whole-item last-writer-wins, a tombstone on
/// delete, items the server would refuse never sent.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  Future<Bookmark> make(SyncDevice d, {String note = '', int at = 61000}) => d
      .bookmarks
      .add(feedUrl: feed.toString(), guid: 'ep-1', positionMs: at, note: note);

  Future<void> insertRaw(
    SyncDevice d, {
    required String id,
    String feedUrl = 'https://a.example.com/feed',
    String guid = 'ep-1',
    int positionMs = 1000,
    String note = '',
    DateTime? updatedAt,
    String deviceId = 'dev-x',
  }) async {
    await d.db
        .into(d.db.bookmarks)
        .insert(
          BookmarksCompanion.insert(
            id: id,
            feedUrl: feedUrl,
            guid: guid,
            positionMs: positionMs,
            note: Value(note),
            createdAt: DateTime.utc(2026, 5, 1),
            updatedAt: updatedAt ?? DateTime.utc(2026, 5, 1),
            deviceId: deviceId,
          ),
        );
    await d.db.enqueueSync(SyncKind.bookmark, id);
  }

  test('the full pull level is 5', () {
    expect(SyncKeys.fullPullLevel, '5');
  });

  test('a device at the level-4 full pull pulls everything once more and '
      'sees a bookmark it missed', () async {
    await a.sync();
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('4')));
    final bookmark = await make(b, note: 'missed');
    await b.sync();

    final before = server.requests.length;
    await a.sync();

    expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
    expect(await a.bookmarks.watchAll().first, [bookmark]);
    expect(await a.setting(SyncKeys.historyPulled), '5');
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });

  test(
    'a bookmark made on A shows on B, unchanged, and is not queued there',
    () async {
      final bookmark = await make(a, note: 'hello');
      await a.sync();
      await b.sync();
      expect(await b.bookmarks.watchAll().first, [bookmark]);
      expect(await b.bookmarks.watchForEpisode(feed, 'ep-1').first, [bookmark]);
      expect(await b.outbox(), isEmpty);
      expect(await a.outbox(), isEmpty);
    },
  );

  test('the item sent is the strict wire shape', () async {
    final bookmark = await make(a, note: 'wire\nshape');
    await a.sync();
    final sent = server.bookmark('u1', bookmark.id)!;
    expect(sent['feed_url'], feed.toString());
    expect(sent['guid'], 'ep-1');
    expect(sent['position_ms'], 61000);
    expect(sent['note'], 'wire\nshape');
    expect(sent['created_at'], ms(a.now));
    expect(sent['removed'], isFalse);
    expect(sent['updated_at'], ms(a.now));
    expect(sent['device_id'], await a.db.deviceId());
  });

  test('a note edit wins by stamp: the later one on either device', () async {
    final bookmark = await make(a);
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    b.now = b.now.add(const Duration(minutes: 2));
    await a.bookmarks.setNote(bookmark.id, 'From A');
    await b.bookmarks.setNote(bookmark.id, 'From B');
    // The older edit syncs last: it still loses.
    await b.sync();
    await a.sync();
    await b.sync();
    expect((await a.bookmarks.watchAll().first).single.note, 'From B');
    expect((await b.bookmarks.watchAll().first).single.note, 'From B');
    expect(server.bookmark('u1', bookmark.id)!['note'], 'From B');
  });

  test('a delete is a tombstone that reaches the other device', () async {
    final bookmark = await make(a, note: 'bye');
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    await a.bookmarks.delete(bookmark.id);
    await a.sync();
    expect(server.bookmark('u1', bookmark.id)!['removed'], isTrue);
    expect(server.bookmark('u1', bookmark.id)!['note'], 'bye');
    await b.sync();
    expect(await b.bookmarks.watchAll().first, isEmpty);
    final row = await b.db.select(b.db.bookmarks).getSingle();
    expect(row.removed, isTrue);
    expect(await b.outbox(), isEmpty);
  });

  test('a restore (Undo) reaches the other device', () async {
    final bookmark = await make(a);
    await a.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    await a.bookmarks.delete(bookmark.id);
    a.now = a.now.add(const Duration(minutes: 1));
    await a.bookmarks.restore(bookmark.id);
    await a.sync();
    await b.sync();
    expect(await b.bookmarks.watchAll().first, [bookmark]);
  });

  test('an older edit never revives a tombstone', () async {
    final bookmark = await make(a);
    await a.sync();
    await b.sync();
    b.now = b.now.add(const Duration(minutes: 1));
    await b.bookmarks.setNote(bookmark.id, 'Edited');
    a.now = a.now.add(const Duration(minutes: 2));
    await a.bookmarks.delete(bookmark.id);
    await a.sync();
    await b.sync();
    expect(await b.bookmarks.watchAll().first, isEmpty);
    await a.sync();
    expect(await a.bookmarks.watchAll().first, isEmpty);
  });

  test('the account-bind snapshot sends every bookmark, deleted too', () async {
    final live = await make(a, at: 1000);
    final gone = await make(a, at: 2000);
    await a.bookmarks.delete(gone.id);
    await a.db.delete(a.db.syncOutbox).go();
    await a.engine.reset();
    await a.sync();
    expect(server.bookmark('u1', live.id)!['removed'], isFalse);
    expect(server.bookmark('u1', gone.id)!['removed'], isTrue);
    expect(await a.outbox(), isEmpty);
  });

  test('bookmarks the server would refuse are never sent and do not block the '
      'others', () async {
    final good = await make(a);
    await insertRaw(a, id: 'NOT-A-UUID');
    await insertRaw(a, id: _uuid(1), note: 'x' * 1001);
    await insertRaw(a, id: _uuid(2), note: 'a\u0000b');
    await insertRaw(a, id: _uuid(3), positionMs: -1);
    await insertRaw(a, id: _uuid(4), feedUrl: 'ftp://a.example.com/feed');
    await insertRaw(a, id: _uuid(5), guid: '');
    await insertRaw(a, id: _uuid(6), deviceId: '');
    await insertRaw(a, id: _uuid(7), updatedAt: DateTime.utc(1969, 12, 31));
    await a.sync();
    expect(server.bookmark('u1', good.id), isNotNull);
    for (var i = 1; i <= 7; i++) {
      expect(server.bookmark('u1', _uuid(i)), isNull, reason: 'bad $i');
    }
    expect(server.bookmark('u1', 'NOT-A-UUID'), isNull);
    expect(await a.outbox(), isEmpty);
  });

  test('a note of 1000 emoji (2000 UTF-16 units) is sent', () async {
    final bookmark = await make(a, note: '😀' * 1000);
    await a.sync();
    expect(server.bookmark('u1', bookmark.id), isNotNull);
  });

  test(
    'a remote item outside the limits is ignored, its siblings apply',
    () async {
      server.seedBookmark(
        'u1',
        id: _uuid(1),
        note: 'fine',
        updatedAt: ms(syncEpoch),
      );
      // A newer server may hold values this build refuses (e.g. a longer note).
      server.seedBookmarkRaw('u1', {
        'id': _uuid(2),
        'feed_url': 'https://a.example.com/feed',
        'guid': 'ep-1',
        'position_ms': 5,
        'note': 'y' * 1500,
        'created_at': 0,
        'removed': false,
        'updated_at': ms(syncEpoch),
        'device_id': 'other-device',
      });
      await a.sync();
      final rows = await a.db.select(a.db.bookmarks).get();
      expect([for (final r in rows) r.id], [_uuid(1)]);
      expect(await a.outbox(), isEmpty);
    },
  );

  test(
    'a pulled item that loses to a newer local one changes nothing',
    () async {
      final bookmark = await make(a, note: 'local');
      server.seedBookmark(
        'u1',
        id: bookmark.id,
        note: 'older remote',
        updatedAt: ms(syncEpoch) - 1000,
      );
      await a.sync();
      expect((await a.bookmarks.watchAll().first).single.note, 'local');
      expect(server.bookmark('u1', bookmark.id)!['note'], 'local');
    },
  );

  test(
    'a server-valid device id with an ASCII space is pulled, not queued',
    () async {
      server.seedBookmark(
        'u1',
        id: _uuid(1),
        updatedAt: ms(syncEpoch),
        deviceId: 'Living room',
      );
      await a.sync();
      final rows = await a.db.select(a.db.bookmarks).get();
      expect(rows.map((r) => r.deviceId), ['Living room']);
      expect(await a.outbox(), isEmpty);
    },
  );

  test('a pulled feed URL alias is stored normalized and found by the '
      'episode lookup', () async {
    server.seedBookmark(
      'u1',
      id: _uuid(1),
      feedUrl: 'HTTPS://A.EXAMPLE.COM:443/feed',
      updatedAt: ms(syncEpoch),
    );
    await a.sync();
    final rows = await a.db.select(a.db.bookmarks).get();
    expect(rows.map((r) => r.feedUrl), ['https://a.example.com/feed']);
    final pulled = await a.bookmarks.watchAll().first;
    expect(pulled, hasLength(1));
    expect(await a.bookmarks.watchForEpisode(feed, 'ep-1').first, pulled);
    expect(await a.outbox(), isEmpty);
  });

  test(
    'a pulled feed URL with userinfo (even an empty one) is ignored',
    () async {
      server.seedBookmark(
        'u1',
        id: _uuid(1),
        feedUrl: 'https://@a.example.com/feed',
        updatedAt: ms(syncEpoch),
      );
      await a.sync();
      expect(await a.db.select(a.db.bookmarks).get(), isEmpty);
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
    expect(response.changes.bookmark, isNull);
  });
}

String _uuid(int n) =>
    '3f2504e0-4f89-41d3-9a0c-${n.toString().padLeft(12, '0')}';
