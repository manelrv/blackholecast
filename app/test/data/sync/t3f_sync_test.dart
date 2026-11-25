import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

class _LegacyFields extends FakeSyncServer {
  bool legacy = true;

  @override
  Future<SyncResponse> sync(String token, SyncRequest request) async {
    final result = await super.sync(token, request);
    if (!legacy) return result;
    final json = result.toJson();
    final changes = json['changes'] as Map<String, Object?>;
    for (final r in (changes['listening_stats'] as List? ?? [])) {
      (r as Map).remove('trim_saved_ms');
    }
    for (final r in (changes['podcast_settings'] as List? ?? [])) {
      (r as Map)
        ..remove('trim_level')
        ..remove('voice_boost');
    }
    return decodeSyncResponse(json);
  }
}

void main() {
  test(
    'level 6 recovers extension fields on rows already seen at level 5',
    () async {
      const day = '2026-05-01';
      const feed = 'https://example.com/feed';
      const remote = 'other-device';
      final server = _LegacyFields();
      final d = SyncDevice(server);
      final stamp = ms(d.now);
      server.seedListeningStat(
        'u1',
        day: day,
        feedUrl: feed,
        deviceId: remote,
        listenedMs: 12000,
        trimSavedMs: 7000,
        updatedAt: stamp,
      );
      server.seedPodcastSettings(
        'u1',
        feedUrl: feed,
        deviceId: remote,
        skipIntroSeconds: 15,
        trimLevel: 'strong',
        voiceBoost: true,
        updatedAt: stamp,
      );
      final stats = d.db.select(d.db.listeningStats);
      final settings = d.db.select(d.db.podcastPlaybackSettings);
      await d.sync();
      expect((await stats.getSingle()).trimSavedMs, 0);
      expect((await stats.getSingle()).listenedMs, 12000);
      final old = await settings.getSingle();
      expect(
        [old.trimLevel, old.voiceBoost, old.skipIntroSeconds],
        [null, null, 15],
      );
      await (d.db.update(d.db.settings)
            ..where((r) => r.key.equals(SyncKeys.historyPulled)))
          .write(const SettingsCompanion(value: Value('5')));
      server.legacy = false;
      final before = server.requests.length;
      await d.sync();
      expect(server.requests[before]['cursor'], isNull);
      expect(await d.setting(SyncKeys.historyPulled), SyncKeys.fullPullLevel);
      await d.sync();
      expect(server.requests.last['cursor'], isNotNull);
      final result = await settings.getSingle();
      expect(
        [
          (await stats.getSingle()).trimSavedMs,
          result.trimLevel,
          result.voiceBoost,
        ],
        [7000, 'strong', true],
      );
    },
  );

  test(
    'a full pull that fails between pages keeps replaying until its end',
    () async {
      const feed = 'https://example.com/feed';
      final server = _LegacyFields()..pageSize = 1;
      final d = SyncDevice(server);
      final stamp = ms(d.now);
      for (final day in ['2026-05-01', '2026-05-02']) {
        server.seedListeningStat(
          'u1',
          day: day,
          feedUrl: feed,
          listenedMs: 12000,
          trimSavedMs: 7000,
          updatedAt: stamp,
        );
      }
      await d.sync();
      final stats = d.db.select(d.db.listeningStats);
      expect((await stats.get()).map((r) => r.trimSavedMs), [0, 0]);
      await (d.db.update(d.db.settings)
            ..where((r) => r.key.equals(SyncKeys.historyPulled)))
          .write(const SettingsCompanion(value: Value('5')));
      server.legacy = false;
      var calls = 0;
      server.onRequest = (_) async {
        if (++calls == 2) throw const SyncException(SyncFailureKind.network);
      };
      await expectLater(d.sync(), throwsA(isA<SyncException>()));
      server.onRequest = null;
      expect(await d.setting(SyncKeys.fullPullInProgress), isNotNull);
      await d.sync();
      expect(server.requests.last['cursor'], isNotNull);
      expect((await stats.get()).map((r) => r.trimSavedMs), [7000, 7000]);
      expect(await d.setting(SyncKeys.fullPullInProgress), isNull);
      server.seedListeningStat(
        'u1',
        day: '2026-05-02',
        feedUrl: feed,
        listenedMs: 12000,
        trimSavedMs: 9000,
        updatedAt: stamp,
      );
      await d.sync();
      expect((await stats.get()).map((r) => r.trimSavedMs), [7000, 7000]);
    },
  );

  test(
    'an ordinary pull never lets a same-stamp row overwrite the local one',
    () async {
      const day = '2026-05-01';
      const feed = 'https://example.com/feed';
      const remote = 'other-device';
      final server = _LegacyFields();
      final d = SyncDevice(server);
      final stamp = ms(d.now);
      server.seedListeningStat(
        'u1',
        day: day,
        feedUrl: feed,
        deviceId: remote,
        listenedMs: 12000,
        trimSavedMs: 7000,
        updatedAt: stamp,
      );
      await d.sync();
      server.legacy = false;
      await d.sync();
      await d.sync();
      expect(
        (await d.db.select(d.db.listeningStats).getSingle()).trimSavedMs,
        0,
      );
    },
  );

  test('trim sync keys isolate day, feed and device', () async {
    final server = FakeSyncServer();
    final a = SyncDevice(server);
    final b = SyncDevice(server);
    final feed = Uri.parse('https://example.test/feed');
    final other = Uri.parse('https://other.test/feed');
    const first = '2026-05-01';
    const next = '2026-05-02';
    StatsIncrement item(String d, Uri f, int ms) => StatsIncrement(
      day: d,
      feedUrl: f,
      trimSaved: Duration(milliseconds: ms),
    );
    await a.stats.add([
      item(first, feed, 7),
      item(next, feed, 11),
      item(first, other, 13),
    ]);
    final before = await a.outbox();
    final error = isA<ArgumentError>().having(
      (e) => e.message,
      'message',
      'Counters only grow: a negative increment',
    );
    await expectLater(
      a.stats.add([item(first, feed, 100), item(first, feed, -1)]),
      throwsA(error),
    );
    expect(await a.outbox(), before);
    await b.stats.add([item(first, feed, 17)]);
    await a.sync();
    await b.sync();
    await a.sync();
    final aId = await a.db.deviceId();
    final bId = await b.db.deviceId();
    final expected = {
      (first, feed.toString(), aId): 7,
      (next, feed.toString(), aId): 11,
      (first, other.toString(), aId): 13,
      (first, feed.toString(), bId): 17,
    };
    expect({
      for (final r in server.allListeningStats('u1'))
        (r['day'], r['feed_url'], r['device_id']): r['trim_saved_ms'],
    }, expected);
    for (final d in [a, b]) {
      expect({
        for (final r in await d.db.select(d.db.listeningStats).get())
          (r.day, r.feedUrl, r.deviceId): r.trimSavedMs,
      }, expected);
      expect(
        (await d.stats.watch(const StatsRange(), bucket: StatsBucket.day).first)
            .total
            .trimSaved,
        const Duration(milliseconds: 48),
      );
    }
  });
}
