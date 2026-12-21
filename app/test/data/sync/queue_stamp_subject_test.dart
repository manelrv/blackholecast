import 'dart:io';

import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/local_file_rows.dart';
import '../../support/sync_device.dart';

/// The queue stamp follows the subject of the action: a normal episode stamps
/// and queues, whatever the order ends up as; only My files entries never do.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  late SyncDevice d;
  late DriftQueueRepository queue;
  late Podcast p;
  late LocalFile f1;
  late LocalFile f2;

  setUp(() async {
    d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    queue = DriftQueueRepository(
      d.db,
      clock: () => d.now,
      directory: () async => Directory(fakeLocalFilesDirectory),
    );
    await d.podcasts.subscribe(feed);
    p = (await d.podcasts.watchSubscriptions().first).single;
    f1 = await insertLocalFile(d.db, 'f1');
    f2 = await insertLocalFile(d.db, 'f2');
    // A mixed queue, already synced: g1, f1, g2, f2.
    await queue.addLast(p, p.episodes[0]);
    await queue.addLast(f1.podcast, f1.episode);
    await queue.addLast(p, p.episodes[1]);
    await queue.addLast(f2.podcast, f2.episode);
    await d.sync();
    expect(await d.outbox(), isEmpty);
  });

  Future<DateTime> stamp() async =>
      (await d.db.select(d.db.queueMeta).getSingle()).updatedAt;

  /// Runs [action] a minute later; whether it stamped and queued the queue.
  Future<({bool stamped, bool queued})> run(
    Future<void> Function() action,
  ) async {
    final before = await stamp();
    d.now = d.now.add(const Duration(minutes: 1));
    await action();
    return (
      stamped: (await stamp()) != before,
      queued: (await d.outbox()).contains((SyncKind.queue, '')),
    );
  }

  group('a normal episode stamps and queues, whatever the order becomes', () {
    test('play next on the one that is already first', () async {
      final r = await run(() => queue.playNext(p, p.episodes[0]));
      expect((r.stamped, r.queued), (true, true));
    });

    test('add last on the one that is already last among episodes', () async {
      final r = await run(() => queue.addLast(p, p.episodes[1]));
      expect((r.stamped, r.queued), (true, true));
    });

    test('move an episode', () async {
      final r = await run(() => queue.move(0, 2));
      expect((r.stamped, r.queued), (true, true));
    });

    test('remove an episode', () async {
      final r = await run(() => queue.remove(p, p.episodes[0]));
      expect((r.stamped, r.queued), (true, true));
    });

    test('clear a queue that holds episodes', () async {
      final r = await run(queue.clear);
      expect((r.stamped, r.queued), (true, true));
    });

    test('take the first entry when it is an episode', () async {
      final r = await run(queue.takeFirst);
      expect((r.stamped, r.queued), (true, true));
    });
  });

  group('only My files entries never stamp or queue', () {
    test('add a file, again where it is, and play next', () async {
      var r = await run(() => queue.addLast(f2.podcast, f2.episode));
      expect((r.stamped, r.queued), (false, false));
      r = await run(() => queue.playNext(f1.podcast, f1.episode));
      expect((r.stamped, r.queued), (false, false));
    });

    test('move a file', () async {
      final r = await run(() => queue.move(1, 3));
      expect((r.stamped, r.queued), (false, false));
    });

    test('remove a file', () async {
      final r = await run(() => queue.remove(f1.podcast, f1.episode));
      expect((r.stamped, r.queued), (false, false));
    });

    test('delete the file', () async {
      final library = DriftLocalFileLibrary(
        d.db,
        directory: () async => Directory(fakeLocalFilesDirectory),
      );
      final r = await run(() => library.delete('f1'));
      expect((r.stamped, r.queued), (false, false));
    });

    test('clear a queue that holds only files', () async {
      await queue.clear();
      await d.sync();
      await queue.addLast(f1.podcast, f1.episode);
      final r = await run(queue.clear);
      expect((r.stamped, r.queued), (false, false));
    });
  });
}
