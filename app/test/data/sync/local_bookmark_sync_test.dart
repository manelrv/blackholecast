import 'dart:convert';

import 'dart:io';

import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/local_file_rows.dart';
import '../../support/sync_device.dart';

/// S4 and S7 of `odd/tasks/i42-local-audio.md`: a bookmark on a file of My
/// files is kept on the device, never queued and never sent. A bookmark of a
/// normal episode still syncs, and a non-http(s) URL that is not the reserved
/// one is still refused.
void main() {
  late FakeSyncServer server;
  late SyncDevice d;

  final feed = Uri.parse('https://a.example.com/feed');
  const local = localFilesFeedUrlText;

  setUp(() async {
    server = FakeSyncServer(clock: () => d.now);
    d = SyncDevice(server);
    await d.sync(); // binds the account; nothing pending
    server.requests.clear();
  });

  Future<Bookmark> bookmarkLocal({String note = ''}) => d.bookmarks.add(
    feedUrl: local,
    guid: '0123456789abcdef0123456789abcdef',
    positionMs: 61000,
    note: note,
  );

  test('a bookmark on a file is stored and listed, and queues nothing; a '
      'normal one queues', () async {
    final b = await bookmarkLocal(note: 'proof');
    expect(b.feedUrl, localFilesFeedUrl);
    expect([for (final x in await d.bookmarks.watchAll().first) x.id], [b.id]);
    expect(await d.bookmarks.watchForEpisode(localFilesFeedUrl, b.guid).first, [
      b,
    ]);
    expect(await d.outbox(), isEmpty);

    await d.bookmarks.setNote(b.id, 'changed');
    await d.bookmarks.delete(b.id);
    await d.bookmarks.restore(b.id);
    expect(await d.outbox(), isEmpty);

    final normal = await d.bookmarks.add(
      feedUrl: feed.toString(),
      guid: 'g1',
      positionMs: 1000,
    );
    expect(await d.outbox(), {(SyncKind.bookmark, normal.id)});
  });

  test('nothing about it reaches the server, in a sync or in the first '
      'snapshot', () async {
    await bookmarkLocal(note: 'secret note');
    await d.sync();
    for (final request in server.requests) {
      expect(jsonEncode(request), isNot(contains('secret note')));
      expect(jsonEncode(request), isNot(contains('blackholecast-local')));
    }
    expect(d.engine.lastDroppedCounts, isEmpty);

    // A device that was not bound yet sends its whole snapshot.
    final fresh = SyncDevice(server, userId: 'u2');
    await fresh.bookmarks.add(
      feedUrl: local,
      guid: 'f',
      positionMs: 5,
      note: 'secret note',
    );
    await fresh.bookmarks.add(
      feedUrl: feed.toString(),
      guid: 'g',
      positionMs: 5,
    );
    server.requests.clear();
    await fresh.sync();
    final sent = server.requests.map(jsonEncode).join();
    expect(sent, isNot(contains('secret note')));
    expect(sent, contains('https://a.example.com/feed'));
    expect(fresh.engine.lastDroppedCounts, isEmpty);
  });

  test('other URLs that are not http(s) are still refused', () async {
    for (final url in ['ftp://a.example.com/feed', 'blackholecast-local://x']) {
      await expectLater(
        d.bookmarks.add(feedUrl: url, guid: 'g', positionMs: 1),
        throwsA(isA<InvalidBookmarkException>()),
        reason: url,
      );
    }
    expect(await d.bookmarks.watchAll().first, isEmpty);
    expect(await d.outbox(), isEmpty);
  });

  test('deleting the file deletes its bookmarks, not another file\'s and not '
      'an episode\'s', () async {
    final file = await insertLocalFile(d.db, 'aaaa');
    await insertLocalFile(d.db, 'bbbb');
    final mine = await d.bookmarks.add(
      feedUrl: local,
      guid: file.id,
      positionMs: 1,
    );
    final other = await d.bookmarks.add(
      feedUrl: local,
      guid: 'bbbb',
      positionMs: 2,
    );
    final episode = await d.bookmarks.add(
      feedUrl: feed.toString(),
      guid: 'aaaa',
      positionMs: 3,
    );
    final library = DriftLocalFileLibrary(
      d.db,
      directory: () async => Directory(fakeLocalFilesDirectory),
    );

    await library.delete('aaaa');

    final rows = await d.db.select(d.db.bookmarks).get();
    expect({for (final r in rows) r.id}, {other.id, episode.id});
    expect(rows.any((r) => r.id == mine.id), isFalse, reason: 'no tombstone');
  });
}
