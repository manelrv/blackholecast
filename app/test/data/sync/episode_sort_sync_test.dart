import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The episode order per podcast (the `episode_sort` kind, its own item and
/// stamp) and the global default (the `default_episode_sort` setting), both
/// ways (D45, S6).
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final t0 = ms(syncEpoch);

  setUp(() async {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  List<Map<String, Object?>> sent(String kind) => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})[kind] as List?) ??
              const [])
        item as Map<String, Object?>,
  ];

  Future<PodcastEpisodeSortRow?> row(SyncDevice d) => (d.db.select(
    d.db.podcastEpisodeSorts,
  )..where((r) => r.feedUrl.equals(feedKey))).getSingleOrNull();

  group('per podcast', () {
    test('the order goes as its own item, with an explicit null when '
        'cleared, and the podcast settings item carries no order', () async {
      await a.podcastSettings.setSkipIntro(feed, 30);
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.sync();
      final item = sent('episode_sort').single;
      expect([item['feed_url'], item['sort']], [feedKey, 'longest']);
      expect(
        sent('podcast_settings').single.containsKey('episode_sort'),
        isFalse,
      );
      expect(server.episodeSort('u1', feedKey)?['sort'], 'longest');
      expect(await a.outbox(), isEmpty);
      a.now = a.now.add(const Duration(minutes: 1));
      await a.podcastSettings.setEpisodeSort(feed, null);
      await a.sync();
      final last = sent('episode_sort').last;
      expect(last.containsKey('sort'), isTrue);
      expect(last['sort'], isNull);
      expect(server.episodeSort('u1', feedKey)?['sort'], isNull);
    });

    test('a remote order is applied, adopts the stamp, and queues nothing; '
        'null clears it', () async {
      await a.sync();
      server.seedEpisodeSort(
        'u1',
        feedUrl: feedKey,
        sort: 'shortest',
        updatedAt: t0 + 1000,
        deviceId: 'dev-x',
      );
      await a.sync();
      var r = (await row(a))!;
      expect([r.sort, r.deviceId], ['shortest', 'dev-x']);
      expect(r.updatedAt.toUtc().millisecondsSinceEpoch, t0 + 1000);
      expect(await a.outbox(), isEmpty);
      server.seedEpisodeSort('u1', feedUrl: feedKey, updatedAt: t0 + 2000);
      await a.sync();
      r = (await row(a))!;
      expect(r.sort, isNull);
    });

    test('an older remote order changes nothing', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
      await a.sync();
      server.seedEpisodeSort(
        'u1',
        feedUrl: feedKey,
        sort: 'newest',
        updatedAt: t0 - 5000,
      );
      await a.sync();
      expect((await row(a))!.sort, 'oldest');
    });

    test('an order this build does not know is dropped alone: the other '
        'kinds of the page apply and the local order stays', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
      await a.sync();
      server.seedRawEpisodeSort('u1', {
        'feed_url': feedKey,
        'sort': 'random',
        'updated_at': t0 + 5000,
        'device_id': 'other',
      });
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        skipIntroSeconds: 15,
        updatedAt: t0 + 6000,
      );
      await a.sync();
      expect((await row(a))!.sort, 'oldest');
      expect((await a.podcastSettings.watch(feed).first).skipIntroSeconds, 15);
    });

    test('A sets an order, B receives it, and nothing echoes back', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
      await a.sync();
      await b.sync();
      expect(
        (await b.podcastSettings.watch(feed).first).episodeSort,
        EpisodeSort.oldest,
      );
      expect(await b.outbox(), isEmpty);
    });

    test('a later "Default" on B clears the order on A', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
      await a.sync();
      await b.sync();
      a.now = a.now.add(const Duration(minutes: 1));
      b.now = b.now.add(const Duration(minutes: 1));
      await b.podcastSettings.setEpisodeSort(feed, null);
      await b.sync();
      await a.sync();
      expect((await a.podcastSettings.watch(feed).first).episodeSort, isNull);
    });

    test(
      'a change of the other settings of the podcast on another device '
      'does not touch the order, and the order does not touch them',
      () async {
        await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
        await a.sync();
        await b.sync();
        a.now = a.now.add(const Duration(minutes: 1));
        b.now = b.now.add(const Duration(minutes: 2));
        await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
        await b.podcastSettings.setSkipIntro(feed, 40);
        await b.sync();
        await a.sync();
        await b.sync();
        for (final d in [a, b]) {
          final s = await d.podcastSettings.watch(feed).first;
          expect(
            [s.episodeSort, s.skipIntroSeconds],
            [EpisodeSort.longest, 40],
          );
        }
      },
    );

    test('the first sync of an account sends every stored order', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.shortest);
      await a.db.delete(a.db.syncOutbox).go();
      await a.sync();
      expect(sent('episode_sort').single['sort'], 'shortest');
    });
  });

  group('the global default', () {
    test('goes as a setting and arrives on the other device', () async {
      await a.settings.setDefaultEpisodeSort(EpisodeSort.oldest);
      await a.sync();
      final item = sent('settings').single;
      expect([item['key'], item['value']], ['default_episode_sort', 'oldest']);
      await b.sync();
      expect(
        (await b.settings.watch().first).defaultEpisodeSort,
        EpisodeSort.oldest,
      );
      expect(await b.outbox(), isEmpty);
    });

    test('a remote value that is not an order is refused', () async {
      await a.sync();
      server.seedSetting(
        'u1',
        key: 'default_episode_sort',
        value: 'random',
        updatedAt: t0 + 10,
      );
      await a.sync();
      expect(
        (await a.settings.watch().first).defaultEpisodeSort,
        EpisodeSort.newest,
      );
    });

    test('changing it does not change a podcast with its own order '
        '(S2)', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.settings.setDefaultEpisodeSort(EpisodeSort.oldest);
      await a.sync();
      await b.sync();
      expect(
        (await b.podcastSettings.watch(feed).first).episodeSort,
        EpisodeSort.longest,
      );
      expect(
        (await b.settings.watch().first).defaultEpisodeSort,
        EpisodeSort.oldest,
      );
    });
  });
}
