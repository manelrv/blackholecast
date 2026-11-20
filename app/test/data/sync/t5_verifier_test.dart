// Verifier probes of T5 round 1 (L17), adapted to the redesign: one runner
// (the foreground app), a durable outbox generation, a session-generation
// fence, server-authoritative stamps, a queue that keeps local-only entries.
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import 'dart:async';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  late FakeSyncServer server;
  late SyncDevice device;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final t0 = ms(syncEpoch);

  setUp(() {
    server = FakeSyncServer(clock: () => device.now);
    device = SyncDevice(server);
  });

  List<Map<String, Object?>> sent(String kind) => [
    for (final r in server.requests)
      if (((r['changes'] as Map?) ?? const {})[kind] case final value?)
        if (value is List)
          for (final i in value) i as Map<String, Object?>
        else
          value as Map<String, Object?>,
  ];

  test('1: a generation is never reused after a cleanup or reset', () async {
    await device.states.markPlayed(feed, 'g1');
    server.onRequest = (_) async {
      server.onRequest = null;
      await device.engine.reset(); // the outbox is emptied meanwhile
      await device.states.markPlayed(feed, 'g1'); // frozen clock, new edit
    };
    await device.sync();
    expect(await device.outbox(), {('episode_state', '$feedKey\ng1')});
    await device.sync();
    expect(await device.outbox(), isEmpty);
  });

  test(
    '2: a response for an old session writes nothing after a switch',
    () async {
      server.seedSubscription(
        'u1',
        feedUrl: 'https://remote.example.com/feed',
        updatedAt: t0 + 5,
      );
      final answer = Completer<void>();
      server.onRequest = (_) => answer.future;
      final run = device.engine.run();
      final outcome = run.then<Object?>((_) => null, onError: (Object e) => e);
      await pumpEventQueue();
      // Signed out and in as another account while the response is in flight.
      device.generation++;
      device.userId = 'u2';
      answer.complete();
      final error = await outcome;
      expect(error, isA<SyncException>());
      expect(await device.db.select(device.db.podcasts).get(), isEmpty);
      expect(await device.setting('sync_cursor'), isNull);
      server.onRequest = null;
      server.requests.clear();
      await device.sync();
      expect(server.requests.first['cursor'], isNull);
      expect(await device.db.select(device.db.podcasts).get(), isEmpty);
      expect(await device.setting('sync_account_id'), 'u2');
    },
  );

  test('3: a winning remote queue keeps a local-only entry', () async {
    final longFeed = 'https://long.example.com/${'a' * 2100}';
    await device.db
        .into(device.db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: longFeed,
            title: 'Long',
            type: 'episodic',
            addedAt: syncEpoch,
            updatedAt: syncEpoch,
            deviceId: 'd',
          ),
        );
    await device.db
        .into(device.db.episodes)
        .insert(
          EpisodesCompanion.insert(
            feedUrl: longFeed,
            guid: 'long-1',
            feedIndex: 0,
            title: 'L',
            enclosureUrl: 'https://cdn.example.com/l.mp3',
            type: 'full',
          ),
        );
    await device.db
        .into(device.db.queueItems)
        .insert(
          QueueItemsCompanion.insert(
            feedUrl: longFeed,
            guid: 'long-1',
            position: 0,
            addedAt: syncEpoch,
          ),
        );
    await device.db
        .into(device.db.queueMeta)
        .insert(
          QueueMetaCompanion.insert(
            updatedAt: syncEpoch.subtract(const Duration(hours: 1)),
            deviceId: 'd',
          ),
        );
    await device.podcasts.subscribe(feed);
    server.seedQueue(
      'u1',
      items: [(feedKey, 'g2')],
      updatedAt: t0 + 5000,
      deviceId: 'other',
    );
    await device.sync();
    final rows = [
      for (final r in await (device.db.select(
        device.db.queueItems,
      )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
        r.guid,
    ];
    expect(rows, ['g2', 'long-1'], reason: 'remote order, local-only after');
    // It never reached the server, and the partial state is reported.
    expect(
      sent('queue')
          .expand((q) => q['items']! as List)
          .map((i) => (i as Map)['guid']),
      isNot(contains('long-1')),
    );
    expect(await device.engine.queueNotFullySynced(), isTrue);
  });

  test(
    '4: a remote queue with a newer tombstone does not resurrect it',
    () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      server.seedSubscription(
        'u1',
        feedUrl: feedKey,
        removed: true,
        updatedAt: t0 + 60000,
      );
      server.seedQueue('u1', items: [(feedKey, 'g1')], updatedAt: t0 + 70000);
      await device.sync();
      expect(await device.queue.takeFirst(), isNull);
      expect(await device.db.select(device.db.queueItems).get(), isEmpty);
      expect(await device.queue.watch().first, isEmpty);
    },
  );

  test(
    '4b: tombstone side effects only run for the applied revision',
    () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      server.seedSubscription(
        'u1',
        feedUrl: feedKey,
        removed: true,
        updatedAt: t0 + 60000,
      );
      final engine = device.engineWith(
        // The user subscribes again between the commit and the clean-up.
        afterCommit: () async => device.podcasts.subscribe(feed),
      );
      await engine.run();
      expect(device.unsubscribed, isEmpty);
      expect((await device.podcasts.watchSubscriptions().first), hasLength(1));
    },
  );

  test(
    '4c: the clean-up runs when nothing changed since the tombstone',
    () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      server.seedSubscription(
        'u1',
        feedUrl: feedKey,
        removed: true,
        updatedAt: t0 + 60000,
      );
      await device.sync();
      expect(device.unsubscribed, [feed]);
    },
  );

  test(
    '5: a device a day ahead adopts the clamped stamp, then yields',
    () async {
      final fixed = FakeSyncServer(clock: () => syncEpoch);
      final fast = SyncDevice(
        fixed,
        start: syncEpoch.add(const Duration(days: 1)),
      );
      await fast.settings.setSkipBack(10);
      await fast.sync();
      final stamp = await fast.db.select(fast.db.settingStamps).getSingle();
      expect(
        stamp.updatedAt.toUtc(),
        syncEpoch,
        reason: 'the server clamped it',
      );
      fixed.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 60,
        updatedAt: t0 + 1000,
      );
      await fast.sync();
      expect(await fast.setting('skip_back_seconds'), '60');
    },
  );

  test('6: two edits in the same millisecond both reach the server', () async {
    await device.states.savePosition(feed, 'g1', const Duration(seconds: 10));
    await device.sync();
    await device.states.savePosition(feed, 'g1', const Duration(seconds: 20));
    await device.sync();
    expect(server.episodeState('u1', feedKey, 'g1')!['position_ms'], 20000);
    final first = sent('episode_states');
    expect(first[0]['updated_at'], isNot(first[1]['updated_at']));
  });

  test('7 (rejected): a basic-auth feed syncs by its normalized URL, never with credentials', () async {
    await device.podcasts.subscribe(
      Uri.parse('https://user:secret@secure.example.com/feed'),
    );
    await device.podcasts.subscribe(
      Uri.parse('https://t.example.com/feed?token=abc'),
    );
    await device.sync();
    final urls = sent('subscriptions').map((s) => s['feed_url']).toSet();
    expect(urls, {
      'https://secure.example.com/feed',
      'https://t.example.com/feed?token=abc',
    });
    final body = jsonEncode(server.requests);
    expect(body, isNot(contains('secret')));
    expect(body, isNot(contains('user:')));
  });

  test('8: the background worker never touches the account', () {
    expect(
      File('lib/data/background/background_sync.dart').existsSync(),
      isFalse,
    );
    final files = [
      for (final f in Directory('lib/data/background').listSync())
        if (f is File && f.path.endsWith('.dart')) f,
      File('lib/app/background_refresh.dart'),
    ];
    expect(files, isNotEmpty);
    for (final f in files) {
      final text = f.readAsStringSync();
      for (final banned in [
        'account',
        'data/sync',
        'domain/sync',
        'AuthSession',
        'SyncEngine',
      ]) {
        expect(
          text,
          isNot(contains(banned)),
          reason: '${f.path} mentions $banned',
        );
      }
    }
  });
}
