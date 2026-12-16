import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_sync_server.dart';
import '../support/sync_device.dart';

const _kexp = RadioStation(
  id: 'kexp',
  name: 'KEXP',
  streamUrl: 'https://radio.test/kexp',
);
const _rac1 = RadioStation(
  id: 'curated:rac1',
  name: 'RAC1',
  streamUrl: 'https://radio.test/rac1',
);
final _podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
final _episode = Episode(
  guid: 'e',
  title: 'E',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/e.mp3')),
);

/// The presence rule across devices (S4.8, S4.8.1): a station that loads on
/// any device is what the mini player offers on the others once they sync, and
/// an episode that loads on any device takes it away there too.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;
  late FakeEpisodePlayer playerA;
  late FakeEpisodePlayer playerB;

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
    playerA = FakeEpisodePlayer();
    playerB = FakeEpisodePlayer();
  });

  ProviderContainer app(SyncDevice device, FakeEpisodePlayer player) {
    final c = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        lastStationStoreProvider.overrideWithValue(device.lastStation),
        continueListeningProvider.overrideWith((ref) => const []),
      ],
    );
    addTearDown(c.dispose);
    c.read(lastStationTrackerProvider);
    return c;
  }

  Future<void> settle() => pumpEventQueue(times: 50);

  test('a station on A is what the mini player of B offers after the sync, '
      'without restarting B', () async {
    final appA = app(a, playerA);
    final appB = app(b, playerB);
    await appA.read(lastStationProvider.future);
    await appB.read(lastStationProvider.future);
    expect(appB.read(resumeStationProvider), isNull);

    await playerA.playStation(_kexp);
    await settle();
    await a.sync();
    await b.sync();
    await settle();

    expect(appB.read(resumeStationProvider), _kexp);
    expect(playerB.stationCalls, isEmpty, reason: 'offered, not played');
    expect(await b.outbox(), isEmpty);
  });

  test('an episode on B after the station on A: A offers the podcast again '
      'after the sync', () async {
    final appA = app(a, playerA);
    final appB = app(b, playerB);
    await appA.read(lastStationProvider.future);
    await appB.read(lastStationProvider.future);
    await playerA.playStation(_kexp);
    await settle();
    await a.sync();
    await b.sync();
    await settle();
    expect(appB.read(resumeStationProvider), _kexp);

    // Within the two minutes the server tolerates ahead of its own clock.
    b.now = a.now.add(const Duration(minutes: 1));
    await playerB.play(_podcast, _episode);
    await settle();
    expect(appB.read(resumeStationProvider), isNull);
    await b.sync();
    await a.sync();
    await settle();

    expect(appA.read(resumeStationProvider), isNull);
    expect(await a.lastStation.read(), isNull);
  });

  test('whichever played last wins on both devices: station, episode, a '
      'different station', () async {
    final appA = app(a, playerA);
    final appB = app(b, playerB);
    await appA.read(lastStationProvider.future);
    await appB.read(lastStationProvider.future);
    await playerA.playStation(_kexp);
    await settle();
    await a.sync();
    b.now = a.now.add(const Duration(minutes: 1));
    await playerB.play(_podcast, _episode);
    await settle();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 2));
    await playerA.playStation(_rac1);
    await settle();
    await a.sync();
    await b.sync();
    await settle();

    expect(appA.read(resumeStationProvider)?.id, _rac1.id);
    expect(appB.read(resumeStationProvider)?.id, _rac1.id);
  });

  test(
    'an invalid value from the server leaves the station as it was',
    () async {
      final appA = app(a, playerA);
      await appA.read(lastStationProvider.future);
      await playerA.playStation(_kexp);
      await settle();
      await a.sync();
      server.seedSetting(
        'u1',
        key: 'last_station',
        value: {'id': 'x', 'name': '', 'stream_url': 'ftp://x'},
        updatedAt: ms(a.now) + 1000,
      );
      await a.sync();
      await settle();
      expect(appA.read(resumeStationProvider), _kexp);
    },
  );
}
