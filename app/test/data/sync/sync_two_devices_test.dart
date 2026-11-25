import 'package:blackholecast/domain/playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// Two installations of one account converge through the fake server.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;
  late DateTime truth;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();

  setUp(() {
    truth = syncEpoch;
    server = FakeSyncServer(clock: () => truth);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  void tick([Duration by = const Duration(minutes: 1)]) {
    truth = truth.add(by);
    a.now = a.now.add(by);
    b.now = b.now.add(by);
  }

  Future<List<String>> queued(SyncDevice d) async => [
    for (final e in await d.queue.watch().first) e.episode.guid,
  ];

  test('a library built on A shows up on B', () async {
    await a.podcasts.subscribe(feed);
    final p = (await a.podcasts.watchSubscriptions().first).single;
    await a.states.savePosition(feed, 'g1', const Duration(seconds: 42));
    await a.states.markPlayed(feed, 'g2');
    await a.queue.addLast(p, p.episodes[1]);
    await a.queue.addLast(p, p.episodes[0]);
    await a.settings.setSpeed(1.5);
    await a.settings.setHeadsetButtons(HeadsetButtonsMode.episode);
    await a.sync();

    await b.sync();

    final subs = await b.podcasts.watchSubscriptions().first;
    expect(subs.map((s) => s.feedUrl.toString()), [feedKey]);
    expect(subs.single.episodes, hasLength(2), reason: 'fetched after apply');
    expect(
      (await b.states.get(feed, 'g1')).position,
      const Duration(seconds: 42),
    );
    expect((await b.states.get(feed, 'g2')).played, isTrue);
    expect(await queued(b), ['g2', 'g1']);
    final settings = await b.settings.watch().first;
    expect(settings.speed, 1.5);
    expect(settings.headsetButtons, HeadsetButtonsMode.episode);
    expect(await b.outbox(), isEmpty, reason: 'nothing to echo back');
  });

  test('archive and unarchive on A reach B, keeping position and played; '
      'B plays it without unarchiving', () async {
    await a.states.savePosition(feed, 'g1', const Duration(seconds: 42));
    await a.states.archive(feed, 'g1');
    await a.sync();
    await b.sync();
    var s = await b.states.get(feed, 'g1');
    expect(s.archived, isTrue);
    expect(s.position, const Duration(seconds: 42));
    expect(await b.outbox(), isEmpty);

    tick();
    await b.states.savePosition(feed, 'g1', const Duration(seconds: 50));
    await b.sync();
    await a.sync();
    s = await a.states.get(feed, 'g1');
    expect(s.archived, isTrue, reason: 'listening does not unarchive');
    expect(s.position, const Duration(seconds: 50));

    tick();
    await a.states.unarchive(feed, 'g1');
    await a.sync();
    await b.sync();
    s = await b.states.get(feed, 'g1');
    expect(s.archived, isFalse);
    expect(s.position, const Duration(seconds: 50));
  });

  test('archiving does not overwrite a position synced from another device '
      '(R1-001)', () async {
    await a.states.savePosition(feed, 'g1', const Duration(seconds: 90));
    await a.sync();
    tick();
    // B has not received the position yet.
    await b.states.archive(feed, 'g1');
    await b.sync();
    await a.sync();
    await b.sync();
    for (final d in [a, b]) {
      final s = await d.states.get(feed, 'g1');
      expect(s.position, const Duration(seconds: 90));
      expect(s.played, isFalse);
      expect(s.archived, isTrue);
    }
  });

  test('the later change wins whichever device syncs first', () async {
    await a.states.savePosition(feed, 'g1', const Duration(seconds: 10));
    await a.sync();
    await b.sync();
    tick();
    await a.states.savePosition(feed, 'g1', const Duration(seconds: 100));
    tick();
    await b.states.markPlayed(feed, 'g1');

    await b.sync();
    await a.sync();
    await b.sync();

    for (final d in [a, b]) {
      final s = await d.states.get(feed, 'g1');
      expect(s.played, isTrue);
      expect(s.position, Duration.zero);
    }
  });

  test('markUnplayed on B reaches A: unplayed, position 0', () async {
    await a.states.markPlayed(feed, 'g1');
    await a.sync();
    await b.sync();
    tick();
    await b.states.markUnplayed(feed, 'g1');
    await b.sync();
    await a.sync();
    for (final d in [a, b]) {
      final s = await d.states.get(feed, 'g1');
      expect(s.played, isFalse);
      expect(s.playedAt, isNull);
      expect(s.position, Duration.zero);
    }
  });

  test('a stale position never undoes a newer played', () async {
    await a.states.markPlayed(feed, 'g1');
    tick();
    await b.states.savePosition(feed, 'g1', const Duration(seconds: 5));
    // The older "played" reaches the server after the newer position.
    await b.sync();
    await a.sync();
    await b.sync();
    for (final d in [a, b]) {
      expect(
        (await d.states.get(feed, 'g1')).position,
        const Duration(seconds: 5),
      );
    }
  });

  test(
    'an unsubscribe on A removes the podcast and its queue rows on B',
    () async {
      await a.podcasts.subscribe(feed);
      await a.sync();
      await b.sync();
      final p = (await b.podcasts.watchSubscriptions().first).single;
      await b.queue.addLast(p, p.episodes[0]);
      await b.sync();
      tick();

      await a.podcasts.unsubscribe(feed);
      await a.sync();
      await b.sync();

      expect(await b.podcasts.watchSubscriptions().first, isEmpty);
      expect(await queued(b), isEmpty);
      expect(b.unsubscribed, [feed]);
      expect(await b.outbox(), isEmpty);
    },
  );

  test('a resubscribe on A brings the podcast back on B', () async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    await b.sync();
    tick();
    await b.podcasts.unsubscribe(feed);
    await b.sync();
    await a.sync();
    expect(await a.podcasts.watchSubscriptions().first, isEmpty);
    tick();
    await a.podcasts.subscribe(feed);
    await a.sync();
    await b.sync();
    expect(await b.podcasts.watchSubscriptions().first, hasLength(1));
  });

  test('both devices unsubscribe: still one tombstone, converged', () async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    await b.sync();
    tick();
    await a.podcasts.unsubscribe(feed);
    tick();
    await b.podcasts.unsubscribe(feed);
    await a.sync();
    await b.sync();
    await a.sync();
    expect(await a.podcasts.watchSubscriptions().first, isEmpty);
    expect(await b.podcasts.watchSubscriptions().first, isEmpty);
    expect(await a.outbox(), isEmpty);
    expect(await b.outbox(), isEmpty);
  });

  test('a device whose clock runs ahead does not win forever', () async {
    final fast = SyncDevice(
      server,
      start: syncEpoch.add(const Duration(hours: 1)),
    );
    await fast.sync(); // learns it is one hour ahead
    expect(await fast.db.clockOffsetMs(), -3600000);
    tick();
    fast.now = fast.now.add(const Duration(minutes: 1));
    await fast.settings.setSkipBack(10);
    tick();
    fast.now = fast.now.add(const Duration(minutes: 1));
    await b.sync();
    await b.settings.setSkipBack(60);
    await fast.sync();
    await b.sync();
    expect((await b.settings.watch().first).skipBack, 60);
    await fast.sync();
    expect((await fast.settings.watch().first).skipBack, 60);
  });

  test('the first sync of a second device merges both ways', () async {
    await a.podcasts.subscribe(feed);
    await a.settings.setSkipBack(10);
    await a.sync();
    final other = Uri.parse('https://b.example.com/feed');
    await b.podcasts.subscribe(other);
    await b.states.markPlayed(other, 'g1');
    await b.sync();
    await a.sync();
    for (final d in [a, b]) {
      final urls = (await d.podcasts.watchSubscriptions().first)
          .map((p) => p.feedUrl.toString())
          .toSet();
      expect(urls, {feedKey, other.toString()});
    }
    expect((await a.states.get(other, 'g1')).played, isTrue);
    expect((await b.settings.watch().first).skipBack, 10);
  });
}
