import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// `skip_sponsor_chapters` of the `podcast_settings` item (D23, S2).
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  Future<PodcastPlaybackSettingsRow?> row(SyncDevice d) => (d.db.select(
    d.db.podcastPlaybackSettings,
  )..where((r) => r.feedUrl.equals(feedKey))).getSingleOrNull();

  List<Map<String, Object?>> sent() => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})['podcast_settings']
                  as List?) ??
              const [])
        item as Map<String, Object?>,
  ];

  test('the full pull level is 10 (8 added the sponsor flag, 9 the generated '
      'transcripts, 10 the episode orders)', () {
    expect(SyncKeys.fullPullLevel, '10');
  });

  test('the flag goes as a bool and a second device receives it', () async {
    await a.podcastSettings.setSkipSponsorChapters(feed, true);
    await a.sync();
    expect(sent().single['skip_sponsor_chapters'], true);
    expect(
      server.podcastSettings('u1', feedKey)?['skip_sponsor_chapters'],
      true,
    );
    await b.sync();
    expect((await row(b))!.skipSponsorChapters, isTrue);
    expect(await b.outbox(), isEmpty, reason: 'applied, not queued');
  });

  test(
    'null (off) is omitted or null on the wire and applies as null',
    () async {
      await a.podcastSettings.setSkipIntro(feed, 10);
      await a.sync();
      expect(sent().single['skip_sponsor_chapters'], isNull);
      await b.sync();
      expect((await row(b))!.skipSponsorChapters, isNull);
    },
  );

  test('a device at level 7 pulls once more and gets a flag it missed '
      '(same-stamp replay)', () async {
    await a.sync();
    final stamp = ms(a.now);
    // Row already stored with the same stamp but without the flag, as an
    // older build left it.
    await a.db
        .into(a.db.podcastPlaybackSettings)
        .insert(
          PodcastPlaybackSettingsCompanion.insert(
            feedUrl: feedKey,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true),
            deviceId: 'other-device',
          ),
        );
    server.seedPodcastSettings(
      'u1',
      feedUrl: feedKey,
      skipSponsorChapters: true,
      updatedAt: stamp,
    );
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('7')));
    final before = server.requests.length;
    await a.sync();
    expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
    expect((await row(a))!.skipSponsorChapters, isTrue);
    expect(await a.setting(SyncKeys.historyPulled), SyncKeys.fullPullLevel);
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });
}
