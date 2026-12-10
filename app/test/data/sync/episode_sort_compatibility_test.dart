import 'dart:convert';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The episode order across server versions (D45, S8). The order is its own
/// item with its own stamp, so no device or server that does not know it can
/// erase it, and the app only sends it (and the default order) in a request
/// that follows an answer of the same server that lists the `episode_sort`
/// capability: an old server never receives it, so it can neither drop it
/// while answering 200 nor refuse a request for it, and a clear waits like a
/// set.
///
/// The two probes of the independent verifier are adapted to the new design:
/// the mock server stores the `episode_sort` kind instead of a field of
/// `podcast_settings`, and sends `capabilities` once it is "upgraded".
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
        var sortsSentToLegacy = 0;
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
        Map<String, Object?>? storedSort;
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
              if (prior == null || at > prior) {
                stored = item;
                seq++;
              }
            }
            for (final raw in (changes?['episode_sort'] as List?) ?? const []) {
              if (legacy) {
                sortsSentToLegacy++;
              } else {
                storedSort = Map<String, Object?>.from(raw as Map);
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
                    if (seq > cursor && stored != null) stored,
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
        expect(sortsSentToLegacy, 0, reason: 'an old server is sent no order');
        legacy = false;
        await d.sync();
        if (push) {
          expect(storedSort?['sort'], 'longest');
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

    test('(a) the first capable pull keeps an unconfirmed sort on a row '
        'another device changed: both survive', () async {
      server.supportsEpisodeSort = false;
      await a.podcastSettings.setSkipIntro(feed, 10);
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['skip_intro_seconds'], 10);
      expect(server.unsupportedSortsReceived, 0);
      expect(await a.outbox(), contains(('episode_sort', feedKey)));

      // A legacy device changes the intro later, while the server is old.
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        skipIntroSeconds: 45,
        updatedAt: ms(a.now) + 60 * 1000,
        deviceId: 'legacy-device',
      );

      // The server is upgraded before A pulls the legacy device's change.
      server.supportsEpisodeSort = true;
      await a.sync();
      final settings = server.podcastSettings('u1', feedKey)!;
      expect(settings['skip_intro_seconds'], 45);
      expect(settings['device_id'], 'legacy-device', reason: 'not rewritten');
      expect(server.episodeSort('u1', feedKey)?['sort'], 'longest');
      final local = await a.podcastSettings.watch(feed).first;
      expect(
        [local.skipIntroSeconds, local.episodeSort],
        [45, EpisodeSort.longest],
      );
      expect(await a.outbox(), isEmpty);
      await b.sync();
      final onB = await b.podcastSettings.watch(feed).first;
      expect(
        [onB.skipIntroSeconds, onB.episodeSort],
        [45, EpisodeSort.longest],
      );
    });

    test('(b) a legacy edit that lands while the order is published '
        'survives, and the order is published', () async {
      server.supportsEpisodeSort = false;
      await a.sync();
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      server.supportsEpisodeSort = true;
      var seeded = false;
      server.onRequest = (body) async {
        final sorts =
            ((body['changes'] as Map?)?['episode_sort'] as List?) ?? const [];
        if (sorts.isNotEmpty && !seeded) {
          seeded = true;
          server.seedPodcastSettings(
            'u1',
            feedUrl: feedKey,
            skipIntroSeconds: 45,
            updatedAt: ms(a.now) + 1000,
            deviceId: 'legacy-device',
          );
        }
      };
      await a.sync();
      expect(seeded, isTrue);
      expect(server.episodeSort('u1', feedKey)?['sort'], 'longest');
      expect(server.podcastSettings('u1', feedKey)?['skip_intro_seconds'], 45);
      server.onRequest = null;
      await a.sync();
      final local = await a.podcastSettings.watch(feed).first;
      expect(
        [local.skipIntroSeconds, local.episodeSort],
        [45, EpisodeSort.longest],
      );
    });

    test('(c) a clear made during a rollback stays queued, and is published '
        'when the server is restored', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.sync();
      expect(server.episodeSort('u1', feedKey)?['sort'], 'longest');

      // The server is rolled back: no capability, it ignores the kind.
      server.supportsEpisodeSort = false;
      a.now = a.now.add(const Duration(minutes: 1));
      await a.podcastSettings.setEpisodeSort(feed, null);
      await a.sync();
      expect(server.unsupportedSortsReceived, 0);
      expect(await a.outbox(), contains(('episode_sort', feedKey)));
      expect(server.episodeSort('u1', feedKey)?['sort'], 'longest');

      // Restored: it still holds the old order.
      server.supportsEpisodeSort = true;
      await a.sync();
      expect(server.episodeSort('u1', feedKey)?['sort'], isNull);
      expect(await a.outbox(), isEmpty);
      await b.sync();
      expect((await b.podcastSettings.watch(feed).first).episodeSort, isNull);
    });

    test('the default order is not sent to an old server (it would refuse the '
        'whole request); other changes still go, and it goes once the server '
        'says it supports it', () async {
      server.supportsEpisodeSort = false;
      await a.settings.setDefaultEpisodeSort(EpisodeSort.oldest);
      await a.podcastSettings.setSkipIntro(feed, 20);
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['skip_intro_seconds'], 20);
      expect(server.unsupportedSortsReceived, 0);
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

    test('with a server that stores it, a changed order goes in the same '
        'run, once, and an unchanged one is not sent again', () async {
      await a.sync();
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.shortest);
      await a.sync();
      expect(server.episodeSort('u1', feedKey)?['sort'], 'shortest');
      final stamp = server.episodeSort('u1', feedKey)?['updated_at'];
      server.requests.clear();
      a.now = a.now.add(const Duration(minutes: 5));
      await a.sync();
      expect([
        for (final r in server.requests)
          ...((r['changes'] as Map?)?['episode_sort'] as List?) ?? const [],
      ], isEmpty);
      expect(server.episodeSort('u1', feedKey)?['updated_at'], stamp);
    });

    test('a rollback cursor cannot skip a sort on restoration', () async {
      await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      await a.sync();

      server.supportsEpisodeSort = false;
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        skipIntroSeconds: 30,
        updatedAt: ms(a.now) + 1000,
      );
      await b.sync();
      expect((await b.podcastSettings.watch(feed).first).skipIntroSeconds, 30);

      server.supportsEpisodeSort = true;
      await b.sync();
      expect(
        (await b.podcastSettings.watch(feed).first).episodeSort,
        EpisodeSort.longest,
      );
    });

    test(
      'a rollback after the first full pull cannot skip a sort written '
      'before it: the next pull after restoration replays the kind',
      () async {
        await b.sync();
        await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
        await a.sync();
        server.supportsEpisodeSort = false;
        server.seedPodcastSettings(
          'u1',
          feedUrl: feedKey,
          skipIntroSeconds: 30,
          updatedAt: ms(a.now) + 1000,
        );
        await b.sync();
        expect(
          (await b.podcastSettings.watch(feed).first).skipIntroSeconds,
          30,
        );
        server.supportsEpisodeSort = true;
        await b.sync();
        await b.sync();
        expect(
          (await b.podcastSettings.watch(feed).first).episodeSort,
          EpisodeSort.longest,
        );
      },
    );

    test(
      'rollback between probe and upload does not acknowledge a sort',
      () async {
        await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
        server.onRequest = (request) async {
          final changes = request['changes'] as Map?;
          if ((changes?['episode_sort'] as List?)?.isNotEmpty == true) {
            server.supportsEpisodeSort = false;
            server.onRequest = null;
          }
        };
        await a.sync();
        expect(await a.outbox(), contains(('episode_sort', feedKey)));

        server.supportsEpisodeSort = true;
        await a.sync();
        expect(server.episodeSort('u1', feedKey)?['sort'], 'longest');
      },
    );

    test(
      'restoring capability between replay pages does not skip a sort',
      () async {
        server.pageSize = 1;
        server.seedEpisodeSort(
          'u1',
          feedUrl: feedKey,
          sort: 'longest',
          updatedAt: now,
        );
        server.seedPodcastSettings(
          'u1',
          feedUrl: feedKey,
          skipIntroSeconds: 30,
          updatedAt: now + 1,
        );
        server.seedPodcastSettings(
          'u1',
          feedUrl: 'https://b.example.com/feed',
          updatedAt: now + 2,
        );

        server.supportsEpisodeSort = false;
        server.onRequest = (request) async {
          if (request['cursor'] != null) {
            server.supportsEpisodeSort = true;
            server.onRequest = null;
          }
        };
        await b.sync();
        await b.sync();

        final settings = await b.podcastSettings.watch(feed).first;
        expect(settings.skipIntroSeconds, 30);
        expect(settings.episodeSort, EpisodeSort.longest);
      },
    );

    test('a stable capable server is not replayed again after a complete '
        'capable replay', () async {
      server.pageSize = 1;
      server.seedEpisodeSort(
        'u1',
        feedUrl: feedKey,
        sort: 'longest',
        updatedAt: now,
      );
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        skipIntroSeconds: 30,
        updatedAt: now + 1,
      );
      await b.sync();
      expect(
        (await b.podcastSettings.watch(feed).first).episodeSort,
        EpisodeSort.longest,
      );
      server.requests.clear();
      await b.sync();
      await b.sync();
      expect(server.requests.map((r) => r['cursor']), everyElement(isNotNull));
    });
  });

  // The matrix of every way the capability, the replay and the outbox can
  // meet (S8): the server starts capable or old, its capability flips at some
  // request (or between runs, or flaps), the device starts with nothing synced
  // or with level 10 reached, with nothing, a default order, an order or a
  // clear queued, and with one or many pages. When the server is stable and
  // capable again, a bounded number of syncs must leave nothing lost.
  group('the rollback matrix', () {
    const flips = {
      'none': <int>{},
      'between-runs': <int>{},
      'req1': {1},
      'req2': {2},
      'req3': {3},
      'flap12': {1, 2},
    };
    final feedX = 'https://x.example.com/feed';
    final feedY = 'https://y.example.com/feed';
    final feedW = 'https://w.example.com/feed';
    final feedZ = 'https://z.example.com/feed';

    for (final startCapable in [true, false]) {
      for (final MapEntry(key: flipName, value: flipAt) in flips.entries) {
        for (final level10 in [false, true]) {
          for (final outbox in ['none', 'default', 'sort', 'clear']) {
            for (final pageSize in [1, 500]) {
              final name =
                  'start=${startCapable ? 'capable' : 'old'} flip=$flipName '
                  'level=${level10 ? '10' : 'first'} outbox=$outbox '
                  'page=$pageSize';
              test(name, () async {
                late SyncDevice d;
                final server = FakeSyncServer(clock: () => d.now);
                d = SyncDevice(server);
                server.pageSize = pageSize;
                if (level10) await d.sync();

                // What the other devices wrote while the server was capable
                // (the kind is not stored by an old one), and legacy ones.
                server.seedEpisodeSort(
                  'u1',
                  feedUrl: feedX,
                  sort: 'longest',
                  updatedAt: now + 10,
                  deviceId: 'dev-a',
                );
                server.seedEpisodeSort(
                  'u1',
                  feedUrl: feedW,
                  sort: 'newest',
                  updatedAt: now - 5000,
                  deviceId: 'dev-a',
                );
                server.seedPodcastSettings(
                  'u1',
                  feedUrl: feedX,
                  skipIntroSeconds: 30,
                  updatedAt: now + 20,
                  deviceId: 'legacy',
                );
                server.seedPodcastSettings(
                  'u1',
                  feedUrl: feedY,
                  skipOutroSeconds: 15,
                  updatedAt: now + 30,
                  deviceId: 'legacy',
                );
                switch (outbox) {
                  case 'default':
                    await d.settings.setDefaultEpisodeSort(EpisodeSort.oldest);
                  case 'sort':
                    await d.podcastSettings.setEpisodeSort(
                      Uri.parse(feedZ),
                      EpisodeSort.shortest,
                    );
                  case 'clear':
                    await d.podcastSettings.setEpisodeSort(
                      Uri.parse(feedW),
                      EpisodeSort.newest,
                    );
                    await d.podcastSettings.setEpisodeSort(
                      Uri.parse(feedW),
                      null,
                    );
                }

                server.supportsEpisodeSort = startCapable;
                var n = 0;
                server.onRequest = (_) async {
                  n++;
                  if (flipAt.contains(n)) {
                    server.supportsEpisodeSort = !server.supportsEpisodeSort;
                  }
                };
                Future<void> syncSafely() async {
                  try {
                    await d.sync();
                  } on SyncException {
                    // An old server may refuse a request; sync must recover.
                  }
                }

                await syncSafely();
                if (flipName == 'between-runs') {
                  server.supportsEpisodeSort = !server.supportsEpisodeSort;
                  await syncSafely();
                }

                // Stable and capable again.
                server.supportsEpisodeSort = true;
                server.onRequest = null;
                for (var i = 0; i < 3; i++) {
                  await d.sync();
                }

                // (a) every sort on the server is here, and the other way.
                for (final f in [feedX, feedW, feedZ]) {
                  final local =
                      (await d.podcastSettings.watch(Uri.parse(f)).first)
                          .episodeSort
                          ?.name;
                  expect(
                    local,
                    server.episodeSort('u1', f)?['sort'],
                    reason: f,
                  );
                }
                if (outbox != 'clear') {
                  expect(
                    (await d.podcastSettings.watch(Uri.parse(feedX)).first)
                        .episodeSort,
                    EpisodeSort.longest,
                  );
                }
                // (b) every queued order, default or clear is on the server.
                expect(await d.outbox(), isEmpty);
                if (outbox == 'default') {
                  expect(
                    server.setting('u1', 'default_episode_sort')?['value'],
                    'oldest',
                  );
                }
                if (outbox == 'sort') {
                  expect(server.episodeSort('u1', feedZ)?['sort'], 'shortest');
                }
                if (outbox == 'clear') {
                  expect(server.episodeSort('u1', feedW)?['sort'], isNull);
                }
                // (c) the legacy values of other devices are intact.
                expect(
                  (await d.podcastSettings.watch(Uri.parse(feedX)).first)
                      .skipIntroSeconds,
                  30,
                );
                expect(
                  (await d.podcastSettings.watch(Uri.parse(feedY)).first)
                      .skipOutroSeconds,
                  15,
                );
                expect(
                  server.podcastSettings('u1', feedX)?['device_id'],
                  'legacy',
                );
                // (d) once stable there is no further full replay.
                server.requests.clear();
                await d.sync();
                expect(
                  server.requests.map((r) => r['cursor']),
                  everyElement(isNotNull),
                );
              });
            }
          }
        }
      }
    }
  });
}
