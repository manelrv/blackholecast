import 'dart:convert';

import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The last station played as a synced setting (`last_station`, live radio
/// D52, S4.8.1): both ways, last writer wins, the clear, the capability gate
/// (an old server refuses the key and with it the whole request) and values
/// the app must not trust.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  const key = SyncedSettings.lastStation;

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  const rac1 = RadioStation(
    id: 'curated:rac1',
    name: 'RAC1',
    streamUrl: 'https://radio.example/rac1.m3u8',
    favicon: 'https://radio.example/rac1.png',
    countryCode: 'ES',
    languages: ['catalan'],
    hls: true,
    curated: true,
  );
  const flaix = RadioStation(
    id: 'flaix',
    name: 'Flaix FM',
    streamUrl: 'http://radio.example/flaix',
  );
  LastStation last(RadioStation s, SyncDevice d) => LastStation(s, d.now);

  /// The `last_station` items the app sent, in order.
  List<Map<String, Object?>> sent() => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})['settings']
                  as List?) ??
              const [])
        if ((item as Map)['key'] == key) item as Map<String, Object?>,
  ];

  Map<String, Object?> wire(RadioStation s, int playedAt) => {
    'id': s.id,
    'name': s.name,
    'stream_url': s.streamUrl,
    'favicon': s.favicon,
    'country_code': s.countryCode,
    'languages': s.languages,
    'hls': s.hls,
    'played_at': playedAt,
  };

  group('both ways', () {
    test('a station goes as the setting, with the whole snapshot', () async {
      await a.lastStation.write(last(rac1, a));
      await a.sync();
      final item = sent().single;
      expect(item, {
        'key': key,
        'value': wire(rac1, ms(a.now)),
        'updated_at': item['updated_at'],
        'device_id': await a.db.deviceId(),
      });
      expect(server.setting('u1', key), isNotNull);
      expect(await a.outbox(), isEmpty);
    });

    test('B reads the station A played, and nothing echoes back', () async {
      await a.lastStation.write(last(rac1, a));
      await a.sync();
      await b.sync();
      final read = (await b.lastStation.read())!;
      expect(read.station, rac1);
      expect(read.playedAt.millisecondsSinceEpoch, ms(a.now));
      expect(await b.outbox(), isEmpty);
      server.requests.clear();
      await b.sync();
      expect(sent(), isEmpty);
    });

    test('a clear goes as null and B reads none after it', () async {
      await a.lastStation.write(last(rac1, a));
      await a.sync();
      await b.sync();
      b.now = b.now.add(const Duration(minutes: 1));
      await b.lastStation.clear();
      await b.sync();
      expect(sent().last['value'], isNull);
      expect(sent().last.containsKey('value'), isTrue);
      await a.sync();
      expect(await a.lastStation.read(), isNull);
      expect(await a.setting(key), 'null');
      expect(await a.outbox(), isEmpty);
    });

    test('an episode on B after a station on A: A shows none after the '
        'sync, even though B never pulled the station', () async {
      await a.lastStation.write(last(rac1, a));
      await a.sync();
      b.now = a.now.add(const Duration(minutes: 1));
      await b.lastStation.clear();
      await b.sync();
      await a.sync();
      expect(await a.lastStation.read(), isNull);
      await b.sync();
      expect(await b.lastStation.read(), isNull);
    });

    test(
      'every episode load stamps a fresh clear, even over a stored clear',
      () async {
        await b.lastStation.clear();
        await b.sync();
        expect(sent(), hasLength(1));
        b.now = b.now.add(const Duration(minutes: 1));
        await b.lastStation.clear();
        expect(await b.outbox(), {(SyncKind.setting, key)});
        await b.sync();
        expect(sent(), hasLength(2));
        expect(server.setting('u1', key)!['updated_at'], ms(b.now));
      },
    );

    test('last writer wins: an older remote loses, a newer one wins, the '
        'greater device id breaks a tie', () async {
      await a.lastStation.write(last(rac1, a));
      final stamp = ms(a.now);
      await a.sync();
      server.seedSetting(
        'u1',
        key: key,
        value: wire(flaix, 1),
        updatedAt: stamp - 5000,
      );
      await a.sync();
      expect((await a.lastStation.read())!.station, rac1);
      server.seedSetting(
        'u1',
        key: key,
        value: wire(flaix, 2),
        updatedAt: stamp + 5000,
        deviceId: 'dev-1',
      );
      await a.sync();
      expect((await a.lastStation.read())!.station, flaix);
      server.seedSetting(
        'u1',
        key: key,
        value: null,
        updatedAt: stamp + 5000,
        deviceId: 'dev-2',
      );
      await a.sync();
      expect(await a.lastStation.read(), isNull);
      server.seedSetting(
        'u1',
        key: key,
        value: wire(rac1, 3),
        updatedAt: stamp + 5000,
        deviceId: 'dev-0',
      );
      await a.sync();
      expect(await a.lastStation.read(), isNull, reason: 'dev-0 < dev-2');
    });

    test('the first sync of an account sends the stored station', () async {
      await a.lastStation.write(last(rac1, a));
      await a.db.delete(a.db.syncOutbox).go();
      await a.sync();
      expect(sent().single['value'], wire(rac1, ms(a.now)));
    });

    test('the station stays out of the data export keys', () {
      expect(SyncedSettings.keys, isNot(contains(key)));
      expect(SyncedSettings.syncedKeys, contains(key));
    });
  });

  group('the capability gate', () {
    test('a server that does not list last_station is never sent the key; '
        'other settings and kinds go as always', () async {
      server.supportsLastStation = false;
      await a.lastStation.write(last(rac1, a));
      await a.settings.setSkipBack(30);
      await a.podcastSettings.setSkipIntro(Uri.parse('https://a.test/f'), 30);
      await a.sync();
      await a.sync();
      expect(server.unsupportedLastStationReceived, 0);
      expect(sent(), isEmpty);
      expect(server.setting('u1', SyncedSettings.skipBack)?['value'], 30);
      expect(
        server.podcastSettings('u1', 'https://a.test/f'),
        isNotNull,
        reason: 'the other kinds are not held up',
      );
      // Nothing is lost: the station waits, and still shows here.
      expect(await a.outbox(), {(SyncKind.setting, key)});
      expect((await a.lastStation.read())!.station, rac1);
    });

    test('the station is delivered after the server upgrades, in the same '
        'run that sees the capability', () async {
      server.supportsLastStation = false;
      await a.lastStation.write(last(rac1, a));
      await a.sync();
      expect(server.setting('u1', key), isNull);
      server.supportsLastStation = true;
      server.requests.clear();
      await a.sync();
      expect(server.setting('u1', key)?['value'], wire(rac1, ms(a.now)));
      expect(await a.outbox(), isEmpty);
      await b.sync();
      expect((await b.lastStation.read())!.station, rac1);
    });

    test('a clear waits like a station', () async {
      server.supportsLastStation = false;
      await a.lastStation.clear();
      await a.sync();
      expect(server.unsupportedLastStationReceived, 0);
      expect(await a.outbox(), {(SyncKind.setting, key)});
      server.supportsLastStation = true;
      await a.sync();
      expect(server.setting('u1', key)?['value'], isNull);
      expect(await a.outbox(), isEmpty);
    });

    test('after a rollback the new station waits and the stored one stays '
        'on the server', () async {
      await a.lastStation.write(last(rac1, a));
      await a.sync();
      server.supportsLastStation = false;
      a.now = a.now.add(const Duration(minutes: 1));
      await a.lastStation.write(last(flaix, a));
      await a.sync();
      expect(server.unsupportedLastStationReceived, 0);
      expect((server.setting('u1', key)!['value'] as Map)['id'], rac1.id);
      expect(await a.outbox(), {(SyncKind.setting, key)});
      server.supportsLastStation = true;
      await a.sync();
      expect((server.setting('u1', key)!['value'] as Map)['id'], flaix.id);
      expect(await a.outbox(), isEmpty);
    });
  });

  group('what the app does not trust', () {
    Map<String, Object?> bad(String field, Object? value) => {
      ...wire(rac1, 1),
      field: value,
    };

    for (final (name, value) in <(String, Object?)>[
      ('a string', 'RAC1'),
      ('a number', 1),
      ('a list', <Object?>[]),
      ('an empty object', <String, Object?>{}),
      ('no name', {...wire(rac1, 1)}..remove('name')),
      ('an empty id', bad('id', '')),
      ('a name over 200', bad('name', 'x' * 201)),
      ('an ftp stream', bad('stream_url', 'ftp://radio.example/x')),
      ('a stream with credentials', bad('stream_url', 'https://u:p@r.test/')),
      ('a bad favicon', bad('favicon', 'file:///etc/passwd')),
      ('a lower-case country', bad('country_code', 'es')),
      ('languages not a list', bad('languages', 'ca')),
      ('a language that is a number', bad('languages', [1])),
      ('too many languages', bad('languages', List.filled(11, 'ca'))),
      ('hls as text', bad('hls', 'yes')),
      ('played_at as text', bad('played_at', 'now')),
      ('a negative played_at', bad('played_at', -1)),
      ('a fractional played_at', bad('played_at', 1.5)),
    ]) {
      test('an invalid value is ignored: $name', () async {
        await a.lastStation.write(last(flaix, a));
        await a.sync();
        server.seedSetting(
          'u1',
          key: key,
          value: value,
          updatedAt: ms(a.now) + 1000,
        );
        server.seedSetting(
          'u1',
          key: SyncedSettings.skipForward,
          value: 45,
          updatedAt: ms(a.now) + 1000,
        );
        await a.sync();
        expect((await a.lastStation.read())!.station, flaix);
        expect(
          await a.setting(SyncedSettings.skipForward),
          '45',
          reason: 'the other settings of the page apply',
        );
        expect(await a.outbox(), isEmpty);
      });
    }

    test('a stored value that is not a station is not sent', () async {
      await a.sync();
      await a.settings.put(key, '{"id":"x"}');
      await a.sync();
      expect(sent(), isEmpty);
      expect(await a.outbox(), isEmpty, reason: 'dropped, not stuck');
    });
  });

  group('an app from before the setting', () {
    test('a pull that carries last_station decodes, and the unknown key '
        'is skipped like any other', () async {
      // The model of a setting item has not changed: `value` is any JSON.
      final response = decodeSyncResponse(
        jsonDecode(
          jsonEncode({
            'cursor': '1',
            'server_time': 1,
            'more': false,
            'capabilities': ['episode_sort', 'last_station'],
            'changes': {
              'subscriptions': [],
              'episode_states': [],
              'queue': null,
              'settings': [
                {
                  'key': key,
                  'value': wire(rac1, 1),
                  'updated_at': 1,
                  'device_id': 'x',
                },
              ],
            },
          }),
        ) as Map<String, Object?>,
      );
      expect(response.changes.settings.single.key, key);
      expect(response.changes.settings.single.value, isA<Map>());
    });
  });
}
