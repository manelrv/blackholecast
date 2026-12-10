import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../drift/default/generated/schema.dart';
import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  test('level 8 resumes page two of interrupted same-stamp replay and keeps LWW', () async {
    final server = FakeSyncServer(pageSize: 1, clock: () => syncEpoch);
    final old = await SchemaVerifier(GeneratedHelper()).schemaAt(14);
    final raw = old.rawDatabase;
    const key = 'https://example.test/feed';
    raw.execute('INSERT INTO settings (key,value) VALUES (?,?),(?,?)', [
      SyncKeys.historyPulled,
      '7',
      SyncKeys.cursor,
      '2',
    ]);
    raw.execute(
      'INSERT INTO podcast_playback_settings (feed_url,updated_at,device_id) VALUES (?,?,?)',
      [key, syncEpoch.toIso8601String(), 'm'],
    );
    final device = SyncDevice(server, executor: old.newConnection());
    final feed = Uri.parse(key);
    final stamp = ms(syncEpoch);
    Future<Map<String, Object?>> row() async =>
        (await device.db
                .customSelect(
                  'SELECT * FROM podcast_playback_settings WHERE feed_url = ?',
                  variables: [Variable(key)],
                )
                .get())
            .single
            .data;
    void seed(int at, String id, {bool? value, bool absent = false}) =>
        server.seedRawPodcastSettings('u1', {
          'feed_url': key,
          'speed': null,
          'skip_intro_seconds': 0,
          'skip_outro_seconds': 0,
          'episode_sort': null,
          'updated_at': at,
          'device_id': id,
          if (!absent) 'skip_sponsor_chapters': value,
        });
    expect((await row())['skip_sponsor_chapters'], isNull);
    server.seedPodcastSettings(
      'u1',
      feedUrl: 'https://other.test/feed',
      updatedAt: stamp,
    );
    seed(stamp, 'm', value: true);
    var calls = 0;
    server.onRequest = (_) async {
      if (++calls == 2) throw const SyncException(SyncFailureKind.network);
    };
    await expectLater(device.sync(), throwsA(isA<SyncException>()));
    expect(server.requests.first['cursor'], isNull);
    expect(
      await device.setting(SyncKeys.historyPulled),
      SyncKeys.fullPullLevel,
    );
    expect(await device.setting(SyncKeys.fullPullInProgress), '1');
    expect(
      (await device.podcastSettings.watch(feed).first).skipsSponsors,
      isFalse,
    );
    server.onRequest = null;
    await device.sync();
    expect(server.requests.last['cursor'], '1');
    expect(await device.setting(SyncKeys.fullPullInProgress), isNull);
    expect(
      (await device.podcastSettings.watch(feed).first).skipsSponsors,
      isTrue,
    );
    await device.db.customStatement(
      'UPDATE podcast_playback_settings SET device_id = ? WHERE feed_url = ?',
      ['z', key],
    );
    seed(stamp, 'n', value: false);
    await device.sync();
    expect(
      (await row())['skip_sponsor_chapters'],
      1,
      reason: 'equal time, older device loses',
    );
    seed(stamp + 1000, 'a', value: false);
    await device.sync();
    expect((await row())['skip_sponsor_chapters'], 0);
    seed(stamp + 2000, 'a', value: true);
    await device.sync();
    seed(stamp + 3000, 'a', absent: true);
    await device.sync();
    expect((await row())['skip_sponsor_chapters'], isNull);
    expect(
      (await device.podcastSettings.watch(feed).first).skipsSponsors,
      isFalse,
    );
    device.now = syncEpoch.add(const Duration(seconds: 10));
    await device.podcastSettings.setSkipIntro(feed, 10);
    await device.sync();
    final items =
        (server.requests.last['changes'] as Map)['podcast_settings'] as List;
    expect((items.single as Map).containsKey('skip_sponsor_chapters'), isFalse);
    expect(await device.outbox(), isEmpty);
  });
}
