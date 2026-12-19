import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/local_file_rows.dart';
import '../../support/sync_device.dart';

/// S4: an outbox row of a local item that got there some other way is dropped
/// by the request planner, whatever its kind; normal items are unchanged.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');

  test('stale outbox rows of every kind that can name My files are dropped, '
      'the sync succeeds and sends a normal item', () async {
    final server = FakeSyncServer(clock: () => syncEpoch);
    final d = SyncDevice(server);
    await d.sync();
    server.requests.clear();
    final file = await insertLocalFile(d.db, 'aaaa');
    final bookmark = await d.bookmarks.add(
      feedUrl: localFilesFeedUrlText,
      guid: file.id,
      positionMs: 1,
      note: 'private-marker',
    );
    final normal = await d.bookmarks.add(
      feedUrl: feed.toString(),
      guid: 'g1',
      positionMs: 2,
      note: 'public-marker',
    );
    final stale = <(String, String)>[
      (SyncKind.bookmark, bookmark.id),
      (SyncKind.subscription, localFilesFeedUrlText),
      (SyncKind.episodeState, episodeStateKey(localFilesFeedUrlText, 'aaaa')),
      (SyncKind.history, episodeStateKey(localFilesFeedUrlText, 'aaaa')),
      (SyncKind.episodeArchive, episodeStateKey(localFilesFeedUrlText, 'aaaa')),
      (SyncKind.podcastSettings, localFilesFeedUrlText),
      (SyncKind.podcastFolder, localFilesFeedUrlText),
      (SyncKind.episodeSort, localFilesFeedUrlText),
      (
        SyncKind.listeningStats,
        statsKey('2026-05-01', localFilesFeedUrlText, 'dev'),
      ),
    ];
    for (final (kind, key) in stale) {
      await d.db
          .into(d.db.syncOutbox)
          .insert(
            SyncOutboxCompanion.insert(
              kind: kind,
              itemKey: key,
              enqueuedAt: await d.db.allocateOutboxGenerations(),
            ),
          );
    }
    await d.bookmarks.setNote(normal.id, 'public-marker-2');

    await d.sync();

    final sent = server.requests.map(jsonEncode).join();
    expect(sent, isNot(contains('private-marker')));
    expect(sent, isNot(contains('blackholecast-local')));
    expect(sent, contains('public-marker-2'));
    expect(await d.outbox(), isEmpty);
  });

  test('a normal bookmark is still exported and queued as before', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    final b = await d.bookmarks.add(
      feedUrl: feed.toString(),
      guid: 'g1',
      positionMs: 2,
    );
    expect(await d.outbox(), {(SyncKind.bookmark, b.id)});
    final docs = await buildExportDocuments(d.db, syncEpoch);
    expect(jsonEncode(docs['bookmarks.json']), contains(b.id));
  });

  test('re-adding a normal episode where it is still stamps and queues the '
      'queue, as before', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    await d.podcasts.subscribe(feed);
    final p = (await d.podcasts.watchSubscriptions().first).single;
    await d.queue.addLast(p, p.episodes[0]);
    await d.sync();
    expect(await d.outbox(), isEmpty);
    await d.queue.addLast(p, p.episodes[0]);
    expect(await d.outbox(), {(SyncKind.queue, '')});
  });
}
