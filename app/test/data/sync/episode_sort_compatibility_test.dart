import 'dart:convert';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The episode order across server versions (D45, S8): a podcast_settings item
/// without the field never erases a local order or gets lost behind the
/// cursor, an order made while the server is old is published when it is
/// upgraded, and `default_episode_sort` never goes to a server that would
/// refuse it.
///
/// The first two tests are the independent verifier's probes. Adapted: the mock
/// "new" server also sends the `capabilities` list (without it the push case
/// cannot pass by design).
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final now = ms(syncEpoch);

  for (final push in [false, true]) {
    test(
      push
          ? 'a sort upload survives an old server'
          : 'a legacy pull is not lost across a server upgrade',
      () async {
        var legacy = true;
        var seq = push ? 0 : 7;
        Map<String, Object?>? stored = push
            ? null
            : {
                'feed_url': '$feed',
                'speed': null,
                'skip_intro_seconds': 30,
                'skip_outro_seconds': 0,
                'updated_at': now - 1000,
                'device_id': 'other',
              };
        final api = AccountApi(
          baseUrl: Uri.parse('https://sync.example.com'),
          appToken: 'test',
          userAgent: 'test',
          client: MockClient((request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final cursor = int.parse((body['cursor'] as String?) ?? '0');
            final changes = body['changes'] as Map<String, dynamic>?;
            for (final raw
                in (changes?['podcast_settings'] as List?) ?? const []) {
              final item = Map<String, Object?>.from(raw as Map);
              final at = item['updated_at'] as int;
              final prior = stored?['updated_at'] as int?;
              if (prior == null ||
                  at > prior ||
                  (at == prior &&
                      (item['device_id'] as String).compareTo(
                            stored!['device_id'] as String,
                          ) >
                          0)) {
                if (legacy) item.remove('episode_sort');
                stored = item;
                seq++;
              }
            }
            return http.Response(
              jsonEncode({
                'cursor': '${seq > cursor ? seq : cursor}',
                'server_time': now,
                'more': false,
                if (!legacy) 'capabilities': ['episode_sort'],
                'changes': {
                  'subscriptions': [],
                  'episode_states': [],
                  'queue': null,
                  'settings': [],
                  'podcast_settings': [
                    if (seq > cursor && stored != null)
                      {
                        ...stored!,
                        if (!legacy) 'episode_sort': stored!['episode_sort'],
                      },
                  ],
                },
              }),
              200,
            );
          }),
        );
        final d = SyncDevice(
          FakeSyncServer(clock: () => syncEpoch),
          transport: api,
        );
        if (push) {
          await d.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
        }
        try {
          await d.sync();
        } on SyncException {
          // Refusing an incompatible exchange is safe if sync recovers.
        }
        legacy = false;
        await d.sync();
        if (push) {
          expect(stored?['episode_sort'], 'longest');
          expect(await d.outbox(), isEmpty);
        } else {
          expect(
            (await d.podcastSettings.watch(feed).first).skipIntroSeconds,
            30,
          );
        }
      },
    );
  }

  group('against the shared fake server', () {
    late FakeSyncServer server;
    late SyncDevice a;
    late SyncDevice b;

    setUp(() {
      server = FakeSyncServer(clock: () => a.now);
      a = SyncDevice(server);
      b = SyncDevice(server);
    });

    test('a newer edit of another field made on a legacy device while the '
        'server is old is not overwritten when the sort is republished '
        'after the upgrade', () async {
      server.supportsEpisodeSort = false;
      await a.podcastSettings.setSkipIntro(feed, 10);
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['skip_intro_seconds'], 10);
      expect(
        server.podcastSettings('u1', feedKey)?.containsKey('episode_sort'),
        isFalse,
        reason: 'the old server stored no order',
      );

      // A legacy app on another device changes the intro later (its item has
      // no episode_sort).
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        skipIntroSeconds: 45,
        updatedAt: ms(a.now) + 60 * 1000,
        deviceId: 'legacy-device',
      );
      await a.sync();
      var settings = await a.podcastSettings.watch(feed).first;
      expect(settings.skipIntroSeconds, 45, reason: 'applied');
      expect(settings.episodeSort, EpisodeSort.longest, reason: 'kept');

      server.supportsEpisodeSort = true;
      await a.sync();
      final onServer = server.podcastSettings('u1', feedKey)!;
      expect(onServer['episode_sort'], 'longest');
      expect(onServer['skip_intro_seconds'], 45);
      expect(onServer['device_id'], isNot('legacy-device'));
      expect(await a.outbox(), isEmpty);
      await b.sync();
      settings = await b.podcastSettings.watch(feed).first;
      expect(
        [settings.skipIntroSeconds, settings.episodeSort],
        [45, EpisodeSort.longest],
      );
    });

    test('the default order is not sent to an old server (it would refuse '
        'the whole request); other changes still go, and it goes once the '
        'server says it supports it', () async {
      server.supportsEpisodeSort = false;
      await a.settings.setDefaultEpisodeSort(EpisodeSort.oldest);
      await a.podcastSettings.setSkipIntro(feed, 20);
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['skip_intro_seconds'], 20);
      expect([
        for (final r in server.requests)
          for (final s
              in ((r['changes'] as Map?)?['settings'] as List?) ?? const [])
            (s as Map)['key'],
      ], isNot(contains('default_episode_sort')));
      expect(
        await a.outbox(),
        contains(('setting', 'default_episode_sort')),
        reason: 'kept pending',
      );

      server.supportsEpisodeSort = true;
      await a.sync();
      await b.sync();
      expect(
        (await b.settings.watch().first).defaultEpisodeSort,
        EpisodeSort.oldest,
      );
      expect(await a.outbox(), isEmpty);
    });

    test('an order that reached a server that does support it is not '
        'republished', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.shortest);
      await a.sync();
      final stamp = server.podcastSettings('u1', feedKey)?['updated_at'];
      a.now = a.now.add(const Duration(minutes: 5));
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['updated_at'], stamp);
      expect(
        server.podcastSettings('u1', feedKey)?['episode_sort'],
        'shortest',
      );
    });
  });
}
