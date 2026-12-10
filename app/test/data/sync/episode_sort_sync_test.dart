import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The episode order per podcast (the `episode_sort` field of
/// `podcast_settings`) and the global default (the `default_episode_sort`
/// setting), both ways (D45, S6), and the rules of S8(b): the app always
/// writes the key (an explicit null clears), and an item that does not carry it
/// never erases a local order.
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

  Future<PodcastPlaybackSettingsRow?> row(SyncDevice d) => (d.db.select(
    d.db.podcastPlaybackSettings,
  )..where((r) => r.feedUrl.equals(feedKey))).getSingleOrNull();

  group('per podcast', () {
    test('the order goes as a name, and a cleared one as an explicit null '
        '(never omitted, so it clears the stored one)', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.sync();
      expect(sent('podcast_settings').single['episode_sort'], 'longest');
      expect(server.podcastSettings('u1', feedKey)?['episode_sort'], 'longest');
      a.now = a.now.add(const Duration(minutes: 1));
      await a.podcastSettings.setEpisodeSort(feed, null);
      await a.sync();
      final last = sent('podcast_settings').last;
      expect(last.containsKey('episode_sort'), isTrue);
      expect(last['episode_sort'], isNull);
    });

    test('an item with no order set still carries the key as null', () async {
      await a.podcastSettings.setSkipIntro(feed, 30);
      await a.sync();
      final item = sent('podcast_settings').single;
      expect(item.containsKey('episode_sort'), isTrue);
      expect(item['episode_sort'], isNull);
    });

    test('a remote order is applied; null clears it', () async {
      await a.sync();
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        episodeSort: 'shortest',
        updatedAt: t0 + 1000,
      );
      await a.sync();
      expect((await row(a))!.episodeSort, 'shortest');
      expect(await a.outbox(), isEmpty);
      server.seedPodcastSettings('u1', feedUrl: feedKey, updatedAt: t0 + 2000);
      await a.sync();
      expect((await row(a))!.episodeSort, isNull);
    });

    test('an item whose order this build does not know is applied with its '
        'other fields and keeps the local order (never dropped behind the '
        'cursor)', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
      await a.sync();
      for (final (i, value) in <Object?>['random', 5, true].indexed) {
        server.seedRawPodcastSettings('u1', {
          'feed_url': feedKey,
          'speed': null,
          'skip_intro_seconds': 5 + i * 5,
          'skip_outro_seconds': 0,
          'episode_sort': value,
          'updated_at': t0 + 1000 * (i + 1),
          'device_id': 'other-device',
        });
        await a.sync();
        final r = (await row(a))!;
        expect([r.episodeSort, r.skipIntroSeconds], ['oldest', 5 + i * 5]);
      }
    });

    test('S8(b): an item that lacks the key (an old server) is applied with '
        'its other fields and keeps the local order; an explicit null '
        'clears it', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.oldest);
      await a.sync();
      server.seedRawPodcastSettings('u1', {
        'feed_url': feedKey,
        'speed': null,
        'skip_intro_seconds': 5,
        'skip_outro_seconds': 0,
        'updated_at': t0 + 1000,
        'device_id': 'other-device',
      });
      await a.sync();
      var r = (await row(a))!;
      expect([r.episodeSort, r.skipIntroSeconds], ['oldest', 5]);
      expect(await a.outbox(), isEmpty);
      server.seedRawPodcastSettings('u1', {
        'feed_url': feedKey,
        'speed': null,
        'skip_intro_seconds': 5,
        'skip_outro_seconds': 0,
        'episode_sort': null,
        'updated_at': t0 + 2000,
        'device_id': 'other-device',
      });
      await a.sync();
      r = (await row(a))!;
      expect(r.episodeSort, isNull);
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

    test('a later "Por defecto" on B clears the order on A', () async {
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
