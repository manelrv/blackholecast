import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_sync_server.dart';
import '../../support/local_file_rows.dart';
import '../../support/sync_device.dart';

void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  final feeds = {
    feed.toString(): ['g1', 'g2', 'g3', 'g4', 'g5'],
  };
  Future<Directory> directory() async => Directory(fakeLocalFilesDirectory);
  Future<List<String>> rows(SyncDevice d) async => [
    for (final r in await (d.db.select(
      d.db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
      r.guid,
  ];

  test(
    'S4/S7: repeated local add must not beat a podcast queue on another device',
    () async {
      final server = FakeSyncServer(
        clock: () => syncEpoch.add(const Duration(minutes: 5)),
      );
      final a = SyncDevice(server, feeds: feeds);
      final b = SyncDevice(server, feeds: feeds);
      await a.sync();
      await b.podcasts.subscribe(feed);
      final p = (await b.podcasts.watchSubscriptions().first).single;
      await b.queue.addLast(p, p.episodes.first);
      await b.sync();
      final local = await insertLocalFile(a.db, 'local-a');
      await a.queue.addLast(local.podcast, local.episode);
      a.now = syncEpoch.add(const Duration(minutes: 1));
      await a.queue.addLast(local.podcast, local.episode);
      final outbox = await a.outbox();
      final stamp = await a.db.select(a.db.queueMeta).getSingleOrNull();
      await a.sync();
      await b.sync();
      expect(outbox, isEmpty);
      expect(stamp, isNull);
      expect(await rows(a), ['local-a', 'g1']);
      expect(await rows(b), ['g1']);
    },
  );

  test(
    'S4: export is byte-identical after moving a local file ahead of episodes',
    () async {
      final d = SyncDevice(
        FakeSyncServer(clock: () => syncEpoch),
        feeds: feeds,
      );
      await d.podcasts.subscribe(feed);
      final p = (await d.podcasts.watchSubscriptions().first).single;
      await d.queue.addLast(p, p.episodes[0]);
      await d.queue.addLast(p, p.episodes[1]);
      final before = (await buildExportDocuments(
        d.db,
        syncEpoch,
      ))['queue.json'];
      final f = await insertLocalFile(d.db, 'local-export');
      await d.queue.addLast(f.podcast, f.episode);
      await d.queue.playNext(f.podcast, f.episode);
      final after = (await buildExportDocuments(d.db, syncEpoch))['queue.json'];
      expect(jsonEncode(after), jsonEncode(before));
    },
  );

  test(
    'S7: missing predecessor fallback cannot split an anchored local run',
    () async {
      final server = FakeSyncServer(
        clock: () => syncEpoch.add(const Duration(minutes: 5)),
      );
      final d = SyncDevice(server, feeds: feeds);
      await d.podcasts.subscribe(feed);
      final p = (await d.podcasts.watchSubscriptions().first).single;
      final a = await insertLocalFile(d.db, 'local-a');
      final b = await insertLocalFile(d.db, 'local-b');
      final c = await insertLocalFile(d.db, 'local-c');
      await d.queue.addLast(p, p.episodes.firstWhere((e) => e.guid == 'g1'));
      await d.queue.addLast(a.podcast, a.episode);
      await d.queue.addLast(b.podcast, b.episode);
      await d.queue.addLast(p, p.episodes.firstWhere((e) => e.guid == 'g2'));
      await d.queue.addLast(c.podcast, c.episode);
      await d.sync();
      server.seedQueue(
        'u1',
        items: [
          for (final g in ['g3', 'g4', 'g5', 'g1']) (feed.toString(), g),
        ],
        updatedAt: ms(syncEpoch) + 5000,
        deviceId: 'other',
      );
      await d.sync();
      final actual = await rows(d);
      expect(
        actual,
        unorderedEquals([
          'g3',
          'g4',
          'g5',
          'g1',
          'local-a',
          'local-b',
          'local-c',
        ]),
      );
      final i = actual.indexOf('g1');
      expect(actual.sublist(i, i + 3), ['g1', 'local-a', 'local-b']);
    },
  );

  test('S4: request planning also filters a local bookmark with a stale outbox row', () async {
    final server = FakeSyncServer(clock: () => syncEpoch);
    final d = SyncDevice(server);
    await d.sync();
    server.requests.clear();
    final file = await insertLocalFile(d.db, 'bookmarked');
    final b = await d.bookmarks.add(
      feedUrl: localFilesFeedUrlText,
      guid: file.id,
      positionMs: 1,
      note: 'private-marker-i42',
    );
    expect(await d.outbox(), isEmpty);
    await d.db
        .into(d.db.syncOutbox)
        .insert(
          SyncOutboxCompanion.insert(
            kind: SyncKind.bookmark,
            itemKey: b.id,
            enqueuedAt: await d.db.allocateOutboxGenerations(),
          ),
        );
    await d.sync();
    expect(
      server.requests.map(jsonEncode).join(),
      isNot(contains('private-marker-i42')),
    );
  });

  test('S7: a blocked watch cannot reorder snapshots or make autoplay use an old queue', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch), feeds: feeds);
    await d.podcasts.subscribe(feed);
    final p = (await d.podcasts.watchSubscriptions().first).single;
    final f = await insertLocalFile(d.db, 'watch-local');
    await d.queue.addLast(f.podcast, f.episode);
    final entered = Completer<void>();
    final release = Completer<Directory>();
    addTearDown(() {
      if (!release.isCompleted) {
        release.complete(Directory(fakeLocalFilesDirectory));
      }
    });
    final queue = DriftQueueRepository(
      d.db,
      directory: () {
        if (!entered.isCompleted) entered.complete();
        return release.future;
      },
    );
    final observed = <List<String>>[];
    final sawNormal = Completer<void>();
    final sub = queue.watch().listen((items) {
      final guids = [for (final i in items) i.episode.guid];
      observed.add(guids);
      if (guids.length == 1 &&
          guids.single == p.episodes[1].guid &&
          !sawNormal.isCompleted) {
        sawNormal.complete();
      }
    });
    addTearDown(sub.cancel);
    final player = FakeEpisodePlayer();
    final timer = SleepTimer(player, flush: () async {});
    final advancer = QueueAdvancer(
      player: player,
      queue: queue,
      settings: FakePlaybackSettingsRepository(),
      sleepTimer: timer,
      podcasts: FakePodcastRepository.new,
      states: FakeEpisodeStateRepository.new,
    );
    addTearDown(() async {
      await advancer.dispose();
      await timer.dispose();
    });
    await entered.future.timeout(const Duration(seconds: 5));
    await d.queue.clear();
    await d.queue.addLast(p, p.episodes[1]);
    // Autoplay reads the actual database, even while the watch is paused.
    await player.play(p, p.episodes[0]);
    final played = player.states.firstWhere(
      (s) => s.episode?.guid == p.episodes[1].guid,
    );
    player.emit(player.state.copyWith(playing: false, completed: true));
    await played.timeout(const Duration(seconds: 5));
    await d.queue.addLast(p, p.episodes[1]);
    release.complete(await directory());
    await sawNormal.future.timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    expect(observed.first, [f.id]);
    expect(observed.last, [p.episodes[1].guid]);
    expect(advancer.hasNext, isTrue);
  });

  test(
    'S7: explicit Play next wins a two-device conflict even in a mixed queue',
    () async {
      var now = syncEpoch;
      final server = FakeSyncServer(clock: () => now);
      final a = SyncDevice(server, feeds: feeds);
      final b = SyncDevice(server, feeds: feeds);
      await a.podcasts.subscribe(feed);
      final pa = (await a.podcasts.watchSubscriptions().first).single;
      final g1 = pa.episodes.firstWhere((e) => e.guid == 'g1');
      await a.queue.addLast(pa, g1);
      await a.sync();
      await b.sync();
      final pb = (await b.podcasts.watchSubscriptions().first).single;
      final g2 = pb.episodes.firstWhere((e) => e.guid == 'g2');
      final f = await insertLocalFile(a.db, 'offline-local');
      await a.queue.addLast(f.podcast, f.episode);
      expect(await rows(a), ['g1', f.id]);
      expect(await a.outbox(), isEmpty);

      now = b.now = syncEpoch.add(const Duration(minutes: 1));
      await b.queue.clear();
      await b.queue.addLast(pb, g2);
      await b.sync();
      expect(await rows(b), ['g2']);

      // A has not seen B's change. The latest explicit podcast queue action
      // still ought to win by the existing queue LWW rule.
      now = a.now = syncEpoch.add(const Duration(minutes: 2));
      await a.queue.playNext(pa, g1);
      final outbox = await a.outbox();
      final local = (await a.db.select(a.db.queueItems).get()).singleWhere(
        (r) => r.guid == 'g1',
      );
      expect(local.addedAt.toUtc(), now);
      await a.sync();
      await b.sync();
      expect(
        [await rows(a), await rows(b)],
        [
          ['g1', f.id],
          ['g1'],
        ],
      );
      expect(outbox, {(SyncKind.queue, '')});
    },
  );

  test('S7: reordered anchors keep interleaved runs and remote identity collisions do not duplicate them', () async {
    final server = FakeSyncServer(clock: () => syncEpoch);
    final d = SyncDevice(server, feeds: feeds);
    await d.podcasts.subscribe(feed);
    final p = (await d.podcasts.watchSubscriptions().first).single;
    final a = await insertLocalFile(d.db, 'local-a');
    final b = await insertLocalFile(d.db, 'local-b');
    final collision = await insertLocalFile(d.db, 'g3');
    final c = await insertLocalFile(d.db, 'local-c');
    await d.queue.addLast(p, p.episodes.firstWhere((e) => e.guid == 'g1'));
    await d.queue.addLast(a.podcast, a.episode);
    await d.queue.addLast(p, p.episodes.firstWhere((e) => e.guid == 'g2'));
    await d.queue.addLast(b.podcast, b.episode);
    await d.queue.addLast(p, p.episodes.firstWhere((e) => e.guid == 'g4'));
    await d.queue.addLast(collision.podcast, collision.episode);
    await d.queue.addLast(c.podcast, c.episode);
    await d.sync();
    final normal = feed.toString();
    const local = localFilesFeedUrlText;
    server.seedQueue(
      'u1',
      items: [
        (normal, 'g4'),
        (normal, 'g2'),
        (normal, 'g4'),
        (local, 'g3'),
        (normal, 'g1'),
        (local, 'remote-injected'),
        (normal, 'g3'),
      ],
      updatedAt: ms(syncEpoch) + 5000,
    );
    await d.sync();
    final actual = await (d.db.select(
      d.db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get();
    expect(
      [for (final q in actual) (q.feedUrl, q.guid)],
      [
        (normal, 'g4'),
        (local, 'g3'),
        (local, 'local-c'),
        (normal, 'g2'),
        (local, 'local-b'),
        (normal, 'g1'),
        (local, 'local-a'),
        (normal, 'g3'),
      ],
    );
  });
}
