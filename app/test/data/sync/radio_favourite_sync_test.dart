import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_radio_favourites_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// Favourite radio stations as a sync kind (`radio_favourite`, live radio D52,
/// S4.2): both ways, last writer wins, removal and order, and the capability
/// gate (the app sends the kind only after an answer that lists it, so an old
/// server neither loses nor blocks anything).
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final t0 = ms(syncEpoch);
  final feed = Uri.parse('https://a.example.com/feed');

  setUp(() async {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  FavouriteStation station(String id, [String name = 'RAC1']) =>
      FavouriteStation(
        id: id,
        name: name,
        streamUrl: 'https://radio.example/$id.mp3',
        favicon: 'https://radio.example/$id.png',
        countryCode: 'ES',
        languages: const ['ca'],
        hls: true,
      );

  List<Map<String, Object?>> sent() => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})['radio_favourite']
                  as List?) ??
              const [])
        item as Map<String, Object?>,
  ];

  Future<List<String>> ids(SyncDevice d) async => [
    for (final s in await d.radio.watchAll().first) s.id,
  ];

  Future<RadioFavouriteRow?> row(SyncDevice d, String id) => (d.db.select(
    d.db.radioFavourites,
  )..where((r) => r.stationId.equals(id))).getSingleOrNull();

  group('both ways', () {
    test('a favourite goes as its own item with the whole snapshot', () async {
      await a.radio.add(station('curated:rac1'));
      await a.sync();
      final item = sent().single;
      expect(item, {
        'station_id': 'curated:rac1',
        'name': 'RAC1',
        'stream_url': 'https://radio.example/curated:rac1.mp3',
        'favicon': 'https://radio.example/curated:rac1.png',
        'country_code': 'ES',
        'languages': ['ca'],
        'hls': true,
        'position': 0,
        'removed': false,
        'updated_at': item['updated_at'],
        'device_id': await a.db.deviceId(),
      });
      expect(server.radioFavourite('u1', 'curated:rac1'), isNotNull);
      expect(await a.outbox(), isEmpty);
    });

    test('a station without logo and country sends no such keys and '
        'comes back as unknown', () async {
      await a.radio.add(
        const FavouriteStation(
          id: 'x',
          name: 'X',
          streamUrl: 'http://radio.example/x',
        ),
      );
      await a.sync();
      expect(sent().single.containsKey('favicon'), isFalse);
      expect(sent().single['languages'], isEmpty);
      await b.sync();
      final s = (await b.radio.watchAll().first).single;
      expect(
        [s.favicon, s.countryCode, s.languages, s.hls],
        [null, null, isEmpty, false],
      );
    });

    test(
      'A adds, orders and removes; B converges and nothing echoes back',
      () async {
        for (final id in ['a', 'b', 'c']) {
          await a.radio.add(station(id, id.toUpperCase()));
        }
        await a.sync();
        await b.sync();
        expect(await ids(b), ['a', 'b', 'c']);
        expect((await b.radio.watchAll().first)[1].name, 'B');
        expect(await b.outbox(), isEmpty);
        a.now = a.now.add(const Duration(minutes: 1));
        await a.radio.move('c', 0);
        await a.radio.remove('b');
        await a.sync();
        await b.sync();
        expect(await ids(b), ['c', 'a']);
        expect((await row(b, 'b'))!.removed, isTrue);
        expect(await b.outbox(), isEmpty);
        expect(await ids(a), ['c', 'a']);
      },
    );

    test('a remote favourite is applied, adopts the stamp and queues '
        'nothing', () async {
      await a.sync();
      server.seedRadioFavourite(
        'u1',
        stationId: 'remote',
        name: 'Remote',
        favicon: 'https://radio.example/r.png',
        countryCode: 'FR',
        languages: ['fr', 'french'],
        hls: true,
        position: 4,
        updatedAt: t0 + 1000,
        deviceId: 'dev-x',
      );
      await a.sync();
      final r = (await row(a, 'remote'))!;
      expect(
        [r.name, r.countryCode, r.hls, r.position, r.deviceId],
        ['Remote', 'FR', true, 4, 'dev-x'],
      );
      expect(r.updatedAt.toUtc().millisecondsSinceEpoch, t0 + 1000);
      expect(DriftRadioFavouritesRepository.decodeLanguages(r.languages), [
        'fr',
        'french',
      ]);
      expect(await ids(a), ['remote']);
      expect(await a.outbox(), isEmpty);
    });

    test('last writer wins by updated_at, then device id', () async {
      await a.radio.add(station('s'));
      await a.sync();
      server.seedRadioFavourite(
        'u1',
        stationId: 's',
        name: 'Older',
        updatedAt: t0 - 5000,
      );
      await a.sync();
      expect((await row(a, 's'))!.name, 'RAC1', reason: 'older remote loses');
      server.seedRadioFavourite(
        'u1',
        stationId: 's',
        name: 'Newer',
        updatedAt: t0 + 5000,
        deviceId: 'dev-1',
      );
      await a.sync();
      expect((await row(a, 's'))!.name, 'Newer');
      // Same stamp: the greater device id wins on both sides.
      server.seedRadioFavourite(
        'u1',
        stationId: 's',
        name: 'Tie low',
        updatedAt: t0 + 5000,
        deviceId: 'dev-0',
      );
      await a.sync();
      expect((await row(a, 's'))!.name, 'Newer');
      server.seedRadioFavourite(
        'u1',
        stationId: 's',
        name: 'Tie high',
        updatedAt: t0 + 5000,
        deviceId: 'dev-2',
      );
      await a.sync();
      expect((await row(a, 's'))!.name, 'Tie high');
    });

    test('a later removal on B beats an earlier add on A, and a later add '
        'brings it back', () async {
      await a.radio.add(station('s'));
      await a.sync();
      await b.sync();
      b.now = b.now.add(const Duration(minutes: 1));
      await b.radio.remove('s');
      await b.sync();
      await a.sync();
      expect(await ids(a), isEmpty);
      a.now = a.now.add(const Duration(minutes: 2));
      await a.radio.add(station('s', 'Back'));
      await a.sync();
      await b.sync();
      expect((await b.radio.watchAll().first).single.name, 'Back');
    });

    test(
      'a remote tombstone for an unknown station is kept, not shown',
      () async {
        server.seedRadioFavourite(
          'u1',
          stationId: 'gone',
          removed: true,
          updatedAt: t0 + 10,
        );
        await a.sync();
        expect(await ids(a), isEmpty);
        expect((await row(a, 'gone'))!.removed, isTrue);
      },
    );

    test('an item outside the limits is ignored alone: the other items of '
        'the page apply', () async {
      server.seedRawRadioFavourite('u1', {
        'station_id': 'bad',
        'name': 'Bad',
        'stream_url': 'ftp://radio.example/bad',
        'favicon': null,
        'country_code': null,
        'languages': <String>[],
        'hls': false,
        'position': 0,
        'removed': false,
        'updated_at': t0 + 1,
        'device_id': 'other',
      });
      server.seedRawRadioFavourite('u1', {
        'station_id': 'unreadable',
        'name': 'No flags',
        'updated_at': t0 + 1,
        'device_id': 'other',
      });
      server.seedRadioFavourite('u1', stationId: 'good', updatedAt: t0 + 2);
      server.seedPodcastSettings(
        'u1',
        feedUrl: feed.toString(),
        skipIntroSeconds: 15,
        updatedAt: t0 + 3,
      );
      await a.sync();
      expect(await ids(a), ['good']);
      expect(await row(a, 'bad'), isNull);
      expect((await a.podcastSettings.watch(feed).first).skipIntroSeconds, 15);
    });

    test('the first sync of an account sends every stored favourite, '
        'tombstones included', () async {
      await a.radio.add(station('a'));
      await a.radio.add(station('b'));
      await a.radio.remove('b');
      await a.db.delete(a.db.syncOutbox).go();
      await a.sync();
      expect(
        {for (final i in sent()) i['station_id']: i['removed']},
        {'a': false, 'b': true},
      );
    });
  });

  group('the capability gate', () {
    test('a server that does not list radio_favourite is sent none, and '
        'the other kinds go as always', () async {
      server.supportsRadioFavourite = false;
      await a.radio.add(station('s'));
      await a.podcastSettings.setSkipIntro(feed, 30);
      await a.sync();
      await a.sync();
      expect(server.unsupportedRadioReceived, 0);
      expect(sent(), isEmpty);
      expect(await a.outbox(), contains((SyncKind.radioFavourite, 's')));
      expect(server.podcastSettings('u1', feed.toString()), isNotNull);
      expect(
        await a.outbox(),
        isNot(contains((SyncKind.podcastSettings, feed.toString()))),
      );
    });

    test('a server from before the order kind too (nothing new is sent, '
        'nothing blocks)', () async {
      server.supportsRadioFavourite = false;
      server.supportsEpisodeSort = false;
      await a.radio.add(station('s'));
      await a.podcastSettings.setSkipIntro(feed, 30);
      await a.sync();
      expect(server.unsupportedRadioReceived, 0);
      expect(server.podcastSettings('u1', feed.toString()), isNotNull);
      expect(await a.outbox(), {(SyncKind.radioFavourite, 's')});
    });

    test('the favourite waits for the upgrade, then goes in a second '
        'request of the same run', () async {
      server.supportsRadioFavourite = false;
      await a.radio.add(station('s'));
      await a.sync();
      expect(server.radioFavourite('u1', 's'), isNull);
      server.supportsRadioFavourite = true;
      server.requests.clear();
      await a.sync();
      expect(server.radioFavourite('u1', 's'), isNotNull);
      expect(await a.outbox(), isEmpty);
      await b.sync();
      expect(await ids(b), ['s']);
    });

    test('after a rollback the new favourites wait, and the removal of a '
        'stored one is not lost', () async {
      await a.radio.add(station('s'));
      await a.sync();
      server.supportsRadioFavourite = false;
      a.now = a.now.add(const Duration(minutes: 1));
      await a.radio.remove('s');
      await a.radio.add(station('t'));
      await a.sync();
      expect(server.unsupportedRadioReceived, 0);
      expect(await a.outbox(), {
        (SyncKind.radioFavourite, 's'),
        (SyncKind.radioFavourite, 't'),
      });
      server.supportsRadioFavourite = true;
      await a.sync();
      expect(await a.outbox(), isEmpty);
      expect(server.radioFavourite('u1', 's')!['removed'], isTrue);
      expect(server.radioFavourite('u1', 't')!['removed'], isFalse);
    });

    test('a server rolled back between the answers of one run keeps the '
        'favourite queued: its 200 was not a store', () async {
      await a.radio.add(station('s'));
      await a.podcastSettings.setSkipIntro(feed, 30);
      var requests = 0;
      server.onRequest = (_) async {
        // The first request (the other kinds) is answered capable; the
        // favourite goes in the second, which reaches a server that lost it.
        if (++requests == 2) server.supportsRadioFavourite = false;
      };
      await a.sync();
      expect(requests, 2);
      expect(server.unsupportedRadioReceived, 1);
      expect(await a.outbox(), {(SyncKind.radioFavourite, 's')});
      server.onRequest = null;
      server.supportsRadioFavourite = true;
      await a.sync();
      expect(await a.outbox(), isEmpty);
      expect(server.radioFavourite('u1', 's'), isNotNull);
    });
  });

  group('what a device pulls once the server lists the capability', () {
    Future<void> setUpPulled(
      SyncDevice d, {
      required String level,
      required String cursor,
    }) async {
      for (final (k, v) in [
        (SyncKeys.historyPulled, level),
        (SyncKeys.cursor, cursor),
        (SyncKeys.accountId, 'u1'),
      ]) {
        await d.db
            .into(d.db.settings)
            .insertOnConflictUpdate(
              SettingsCompanion(key: Value(k), value: Value(v)),
            );
      }
    }

    String? cursorOf(Map<String, Object?> request) =>
        request['cursor'] as String?;

    test('a device already past the favourites pulls everything once when '
        'the server first lists the capability, then only news', () async {
      server.seedRadioFavourite('u1', stationId: 'early', updatedAt: t0 + 1);
      server.seedPodcastSettings(
        'u1',
        feedUrl: feed.toString(),
        skipIntroSeconds: 5,
        updatedAt: t0 + 2,
      );
      server.seedPodcastSettings(
        'u1',
        feedUrl: 'https://b.example.com/feed',
        skipIntroSeconds: 5,
        updatedAt: t0 + 3,
      );
      // A build that did not know the kind pulled up to the end.
      await setUpPulled(b, level: SyncKeys.fullPullLevel, cursor: '3');
      await b.sync();
      expect(await ids(b), isEmpty, reason: 'this run lowers the level');
      expect(await b.setting(SyncKeys.historyPulled), '9');
      await b.sync();
      expect(await ids(b), ['early']);
      expect(await b.setting(SyncKeys.radioPulled), '1');
      expect(await b.setting(SyncKeys.historyPulled), SyncKeys.fullPullLevel);
      server.requests.clear();
      await b.sync();
      await b.sync();
      expect(
        [for (final r in server.requests) cursorOf(r)],
        [isNotNull, isNotNull],
        reason: 'no further full pull',
      );
    });

    test('a rollback and a second upgrade pull the favourites written in '
        'between', () async {
      await b.sync();
      expect(await b.setting(SyncKeys.radioPulled), '1');
      // Written while the server could list them, then it was rolled back.
      server.seedRadioFavourite('u1', stationId: 'late', updatedAt: t0 + 1);
      server.supportsRadioFavourite = false;
      server.seedPodcastSettings(
        'u1',
        feedUrl: feed.toString(),
        skipIntroSeconds: 5,
        updatedAt: t0 + 2,
      );
      await b.sync(); // the cursor moves past the favourite it was not told of
      expect(await b.setting(SyncKeys.radioPulled), isNull);
      expect(await ids(b), isEmpty);
      server.supportsRadioFavourite = true;
      await b.sync();
      await b.sync();
      expect(await ids(b), ['late']);
      expect(await b.setting(SyncKeys.radioPulled), '1');
      server.requests.clear();
      await b.sync();
      expect(server.requests.single['cursor'], isNotNull);
    });

    test('a full pull with a page from a server without the capability '
        'does not count as complete', () async {
      final paged = FakeSyncServer(pageSize: 1, clock: () => a.now);
      final d = SyncDevice(paged);
      paged.seedRadioFavourite('u1', stationId: 'one', updatedAt: t0 + 1);
      paged.seedRadioFavourite('u1', stationId: 'two', updatedAt: t0 + 2);
      for (final f in ['a', 'b']) {
        paged.seedPodcastSettings(
          'u1',
          feedUrl: 'https://$f.example.com/feed',
          skipIntroSeconds: 5,
          updatedAt: t0 + 3,
        );
      }
      var request = 0;
      paged.onRequest = (_) async {
        // The first page of the full pull comes from a server without it, the
        // later ones from one that lists it.
        paged.supportsRadioFavourite = ++request != 1;
      };
      await d.sync();
      expect(request, greaterThan(1));
      expect(await d.setting(SyncKeys.radioPulled), isNull);
      paged.onRequest = null;
      await d.sync(); // the whole pull again, every page capable
      expect(await ids(d), ['one', 'two']);
      expect(await d.setting(SyncKeys.radioPulled), '1');
    });

    test('a server that never lists it does not cause a full pull on every '
        'run', () async {
      server.supportsRadioFavourite = false;
      await a.sync();
      server.requests.clear();
      await a.sync();
      await a.sync();
      expect(
        [for (final r in server.requests) cursorOf(r)],
        [isNotNull, isNotNull],
      );
      expect(await a.setting(SyncKeys.radioPulled), isNull);
    });
  });
}
