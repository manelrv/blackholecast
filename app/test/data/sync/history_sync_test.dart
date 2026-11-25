import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `history` item kind (S2, S3): what the engine sends, applying remote
/// entries and tombstones, two devices converging, and the one full pull of
/// the first build with history (review advisory, L10).
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final podcast = Podcast(
    feedUrl: feed,
    title: 'Alpha',
    imageUrl: Uri.parse('https://a.example.com/cover.jpg'),
  );
  Episode episode(String guid) => Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://a.example.com/$guid.mp3')),
    duration: const Duration(minutes: 30),
    publishedAt: DateTime.utc(2026, 1, 2),
  );

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  List<Map<String, Object?>> sentHistory() => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})['history'] as List?) ??
              const [])
        item as Map<String, Object?>,
  ];

  Future<List<String>> shown(SyncDevice d) async => [
    for (final e in await d.history.watch().first) e.guid,
  ];

  test(
    'a recorded listen is sent with its snapshot and acknowledged',
    () async {
      await a.history.record(podcast, episode('e1'));

      await a.sync();

      final items = sentHistory();
      expect(items, hasLength(1));
      expect(items.single, containsPair('feed_url', feedKey));
      expect(items.single, containsPair('guid', 'e1'));
      expect(items.single, containsPair('episode_title', 'Episode e1'));
      expect(items.single, containsPair('podcast_title', 'Alpha'));
      expect(
        items.single,
        containsPair('enclosure_url', 'https://a.example.com/e1.mp3'),
      );
      expect(items.single, containsPair('duration_ms', 30 * 60 * 1000));
      expect(items.single, containsPair('removed', false));
      expect(await a.outbox(), isEmpty, reason: 'acknowledged');
      expect(server.history('u1', feedKey, 'e1'), isNotNull);
    },
  );

  test('another device shows the entry, playable from its snapshot', () async {
    await a.history.record(podcast, episode('e1'));
    await a.sync();

    await b.sync();

    final entries = await b.history.watch().first;
    expect(entries.map((e) => e.guid), ['e1']);
    expect(entries.single.episodeTitle, 'Episode e1');
    expect(entries.single.podcastTitle, 'Alpha');
    expect(
      entries.single.episode.enclosure.url,
      Uri.parse('https://a.example.com/e1.mp3'),
    );
    expect(await b.outbox(), isEmpty, reason: 'remote applies queue nothing');
  });

  test('removing one entry and clearing propagate as tombstones', () async {
    await a.history.record(podcast, episode('e1'));
    a.now = a.now.add(const Duration(minutes: 1));
    await a.history.record(podcast, episode('e2'));
    a.now = a.now.add(const Duration(minutes: 1));
    await a.history.record(podcast, episode('e3'));
    await a.sync();
    b.now = a.now;
    await b.sync();
    expect(await shown(b), ['e3', 'e2', 'e1']);

    b.now = b.now.add(const Duration(minutes: 1));
    await b.history.remove(feed, 'e2');
    await b.sync();
    a.now = b.now;
    await a.sync();
    expect(await shown(a), ['e3', 'e1']);
    expect(server.history('u1', feedKey, 'e2')?['removed'], true);

    a.now = a.now.add(const Duration(minutes: 1));
    expect(await a.history.clear(), 2);
    await a.sync();
    b.now = a.now;
    await b.sync();
    expect(await shown(b), isEmpty);
    expect(await shown(a), isEmpty);
  });

  test('a scrubbed tombstone is still a valid item and reaches the other '
      'device scrubbed', () async {
    await a.history.record(podcast, episode('e1'));
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    await a.history.remove(feed, 'e1');
    await a.sync();

    final sent = sentHistory().last;
    expect(sent, containsPair('removed', true));
    expect(sent, containsPair('guid', 'e1'));
    expect(sent['enclosure_url'], isA<String>());
    expect(Uri.parse(sent['enclosure_url'] as String).hasScheme, isTrue);
    expect(await a.outbox(), isEmpty, reason: 'the server accepted it');

    b.now = a.now;
    await b.sync();
    final row = await (b.db.select(
      b.db.listeningHistory,
    )..where((r) => r.guid.equals('e1'))).getSingle();
    expect(row.removed, isTrue);
    expect(row.episodeTitle, '');
    expect(row.podcastTitle, '');
    expect(row.imageUrl, '');
    expect(row.durationMs, 0);
    expect(await shown(b), isEmpty);
  });

  test('an older version pushed after a removal loses the merge', () async {
    await b.history.record(podcast, episode('e1'));
    a.now = a.now.add(const Duration(minutes: 5));
    await a.history.record(podcast, episode('e1'));
    a.now = a.now.add(const Duration(minutes: 1));
    await a.history.remove(feed, 'e1');
    await a.sync();

    await b.sync();

    expect(server.history('u1', feedKey, 'e1')?['removed'], true);
    expect(await shown(b), isEmpty, reason: 'the newer tombstone wins on B');
  });

  test('a later listen brings a cleared entry back on every device', () async {
    await a.history.record(podcast, episode('e1'));
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    await a.history.clear();
    await a.sync();
    await b.sync();
    expect(await shown(b), isEmpty);

    b.now = a.now.add(const Duration(minutes: 1));
    await b.history.record(podcast, episode('e1'));
    await b.sync();
    a.now = b.now;
    await a.sync();

    expect(await shown(a), ['e1']);
  });

  group('the first full pull (L10)', () {
    Map<String, Object?> lastRequest() => server.requests.last;

    test('a build that already synced pulls from a null cursor once', () async {
      await a.history.record(podcast, episode('e1'));
      await a.sync();
      // An installation upgraded from a build without history: a cursor, but
      // no flag.
      final cursor = await a.setting(SyncKeys.cursor);
      expect(cursor, isNotNull);
      await (a.db.delete(
        a.db.settings,
      )..where((s) => s.key.equals(SyncKeys.historyPulled))).go();

      // History B recorded that an older build on A skipped past.
      await b.history.record(podcast, episode('e2'));
      await b.sync();

      await a.sync();
      expect(
        server.requests.where((r) => r['cursor'] == null),
        hasLength(3),
        reason: 'first syncs of A and B, then the full pull of A',
      );
      expect(lastRequest()['cursor'], isNull);
      expect(await a.setting(SyncKeys.historyPulled), isNotNull);
      expect(await shown(a), containsAll(['e1', 'e2']));

      await a.sync();
      expect(lastRequest()['cursor'], isNotNull, reason: 'only once');
    });

    test('a sign-out reset keeps the flag', () async {
      await a.sync();
      expect(await a.setting(SyncKeys.historyPulled), isNotNull);
      await a.engine.reset();
      expect(await a.setting(SyncKeys.historyPulled), isNotNull);
    });
  });

  test('a C1 control (U+0085) in a history URL is never sent', () async {
    await a.history.record(podcast, episode('e1'));
    await (a.db.update(a.db.listeningHistory)).write(
      const ListeningHistoryCompanion(
        enclosureUrl: Value('https://a.example.com/a\u0085b.mp3'),
      ),
    );
    await a.history.record(podcast, episode('e2'));

    await a.sync();

    expect(sentHistory().map((h) => h['guid']), [
      'e2',
    ], reason: 'the server refuses the whole request otherwise');
    expect(await a.outbox(), isEmpty);
  });

  test('a C1 control in a subscription feed URL is never sent', () async {
    const bad = 'https://b.example.com/f\u0085eed';
    await a.db
        .into(a.db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: bad,
            title: 'Bad',
            type: 'episodic',
            addedAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
            deviceId: await a.db.deviceId(),
          ),
        );
    await a.db.enqueueSync(SyncKind.subscription, bad);

    await a.sync();

    final sentFeeds = [
      for (final r in server.requests)
        for (final s
            in (((r['changes'] as Map?) ?? const {})['subscriptions']
                    as List?) ??
                const [])
          (s as Map)['feed_url'],
    ];
    expect(sentFeeds, isNot(contains(bad)));
    expect(await a.outbox(), isEmpty);
  });

  test('an entry the server would refuse is never sent', () async {
    await a.history.record(podcast, episode('e1'));
    await (a.db.update(a.db.listeningHistory)).write(
      const ListeningHistoryCompanion(
        enclosureUrl: Value('https://a.example.com/a b.mp3'),
      ),
    );

    await a.sync();

    expect(sentHistory(), isEmpty);
    expect(await a.outbox(), isEmpty, reason: 'dropped, so it never blocks');
  });

  test('dropped rows are counted by kind and logged once, no values', () async {
    await a.history.record(podcast, episode('e1'));
    await (a.db.update(a.db.listeningHistory)).write(
      const ListeningHistoryCompanion(
        enclosureUrl: Value('https://a.example.com/a b.mp3'),
      ),
    );
    await a.db
        .into(a.db.syncOutbox)
        .insert(
          SyncOutboxCompanion.insert(
            kind: SyncKind.smartList,
            itemKey: 'secret-gone-id',
            enqueuedAt: 999,
          ),
        );
    final lines = <String>[];
    final old = debugPrint;
    debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
    addTearDown(() => debugPrint = old);

    await a.sync();
    await a.sync();

    expect(a.engine.lastDroppedCounts, isEmpty, reason: 'second run: none');
    expect(lines.where((l) => l.startsWith('sync: dropped')), [
      'sync: dropped 1 history, 1 smart_list',
    ]);
    expect(lines.join(), isNot(contains('secret-gone-id')));
    expect(lines.join(), isNot(contains('a b.mp3')));
  });
}
