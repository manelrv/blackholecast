import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// S8 of `odd/tasks/build-22.md`: an episode whose guid embeds credentials
/// (a feed without `<guid>` whose audio URL has `user:password@`) keeps its
/// identity on the device and is never sent to the server. Skip, never
/// refuse: the rest of the push goes on.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  const secret = 'https://user:s3cret@cdn.example.com/private.mp3';
  const token = 'https://t0k3n@cdn.example.com/other.mp3';
  const clean = 'https://cdn.example.com/clean.mp3';
  final podcast = Podcast(feedUrl: feed, title: 'Alpha');
  Episode episode(String guid) => Episode(
    guid: guid,
    title: 'Episode',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/x.mp3')),
    duration: const Duration(minutes: 30),
  );

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  void expectNothingSecretSent() {
    final wire = jsonEncode(server.requests);
    for (final part in ['s3cret', 't0k3n', 'user:', '@cdn']) {
      expect(wire, isNot(contains(part)), reason: part);
    }
  }

  Future<void> writeEverything(SyncDevice d, String guid) async {
    await d.states.savePosition(feed, guid, const Duration(seconds: 30));
    await d.states.archive(feed, guid);
    await d.bookmarks.add(
      feedUrl: feedKey,
      guid: guid,
      positionMs: 1000,
      note: 'n',
    );
    await d.history.record(podcast, episode(guid));
    await d.generate(feed, guid, 'WEBVTT\n\n00:00.000 --> 00:01.000\nhola\n');
  }

  test('no kind of an episode with credentials is pushed; the clean episode '
      'next to it is', () async {
    for (final guid in [secret, token, clean]) {
      await writeEverything(a, guid);
    }

    await a.sync();

    expectNothingSecretSent();
    expect(server.events.where((e) => e.startsWith('put:')), hasLength(1));
    for (final guid in [secret, token]) {
      expect(server.episodeState('u1', feedKey, guid), isNull, reason: guid);
      expect(server.episodeArchive('u1', feedKey, guid), isNull);
      expect(server.history('u1', feedKey, guid), isNull);
    }
    expect(server.episodeState('u1', feedKey, clean), isNotNull);
    expect(server.episodeArchive('u1', feedKey, clean), isNotNull);
    expect(server.history('u1', feedKey, clean), isNotNull);
    expect(await a.outbox(), isEmpty);
    // Bookmarks and transcripts: only the clean one is on the server.
    final sentBookmarks = [
      for (final r in server.requests)
        for (final k
            in (((r['changes'] as Map?) ?? const {})['bookmark'] as List?) ??
                const [])
          (k as Map)['guid'],
    ];
    expect(sentBookmarks, [clean]);
    final sentTranscripts = [
      for (final r in server.requests)
        for (final g
            in (((r['changes'] as Map?) ?? const {})['generated_transcript']
                    as List?) ??
                const [])
          (g as Map)['guid'],
    ];
    expect(sentTranscripts, [clean]);

    // Everything stays here, untouched.
    final state = await a.states.get(feed, secret);
    expect(state.position, const Duration(seconds: 30));
    expect(state.archived, isTrue);
    expect([
      for (final k in await a.bookmarks.watchAll().first) k.guid,
    ], containsAll([secret, token, clean]));
    expect([
      for (final h in await a.history.watch().first) h.guid,
    ], containsAll([secret, token, clean]));
    expect(await a.files.read(feed, secret), isNotNull);
  });

  test('the snapshot of a new account skips them too', () async {
    await writeEverything(a, secret);
    await a.states.savePosition(feed, clean, const Duration(seconds: 5));
    await a.db.delete(a.db.syncOutbox).go();
    await a.engine.reset();

    await a.sync();

    expectNothingSecretSent();
    expect(server.episodeState('u1', feedKey, clean), isNotNull);
    expect(await a.outbox(), isEmpty);
  });

  group('queue', () {
    /// Subscribes (so the queue has its stamp) and replaces the rows.
    Future<void> setQueue(SyncDevice d, List<String> guids) async {
      await d.podcasts.subscribe(feed);
      final p = (await d.podcasts.watchSubscriptions().first).single;
      await d.queue.addLast(p, p.episodes[0]);
      await d.db.delete(d.db.queueItems).go();
      for (final (i, g) in guids.indexed) {
        await d.db
            .into(d.db.queueItems)
            .insert(
              QueueItemsCompanion.insert(
                feedUrl: feedKey,
                guid: g,
                position: i,
                addedAt: d.now,
              ),
            );
      }
    }

    Future<List<String>> rows(SyncDevice d) async => [
      for (final r in await (d.db.select(
        d.db.queueItems,
      )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
        r.guid,
    ];

    List<String> sent() => [
      for (final i in server.queue('u1')!['items']! as List)
        (i as Map)['guid']! as String,
    ];

    test('[A, X, B] pushes [A, B] and keeps X', () async {
      await a.sync();
      await setQueue(a, ['A', secret, 'B']);
      await a.sync();

      expect(sent(), ['A', 'B']);
      expectNothingSecretSent();
      expect(await rows(a), ['A', secret, 'B']);
    });

    test('a remote queue without X never deletes it and keeps the remote '
        'order', () async {
      await a.sync();
      await setQueue(a, ['A', secret, 'B']);
      await a.sync();

      // Another device reordered what it received and added C.
      server.seedQueue(
        'u1',
        items: [(feedKey, 'B'), (feedKey, 'C'), (feedKey, 'A')],
        updatedAt: ms(a.now) + 5000,
        deviceId: 'dev-x',
      );
      await a.sync();

      expect(await rows(a), ['B', 'C', 'A', secret]);
      // Pushing again changes nothing for the others.
      await a.db.enqueueSync(SyncKind.queue, '');
      a.now = a.now.add(const Duration(minutes: 1));
      await a.sync();
      expect(sent(), ['B', 'C', 'A']);
      expectNothingSecretSent();
    });

    test('another device receives [A, B] and nothing else', () async {
      await a.sync();
      await setQueue(a, ['A', secret, 'B']);
      await a.sync();

      await b.sync();

      expect(await rows(b), ['A', 'B']);
    });
  });
}
