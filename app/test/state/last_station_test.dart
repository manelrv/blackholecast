import 'package:blackholecast/domain/continue_listening.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_radio.dart';

const _kexp = RadioStation(
  id: 'kexp',
  name: 'KEXP',
  streamUrl: 'https://radio.test/kexp',
);
final _podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
final _episode = Episode(
  guid: 'e',
  title: 'E',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/e.mp3')),
);

void main() {
  late FakeEpisodePlayer player;
  late MemoryLastStationStore store;
  late List<ContinueItem> items;

  ProviderContainer launch() {
    final c = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        lastStationStoreProvider.overrideWithValue(store),
        continueListeningProvider.overrideWith((ref) => items),
      ],
    );
    addTearDown(c.dispose);
    c.read(lastStationTrackerProvider);
    return c;
  }

  setUp(() {
    player = FakeEpisodePlayer();
    store = MemoryLastStationStore();
    items = [];
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('a station that plays is kept; after a restart it is offered', () async {
    final first = launch();
    await first.read(lastStationProvider.future);
    await player.playStation(_kexp);
    await settle();
    expect(store.value!.station, _kexp);

    final second = launch(); // the app restarted: nothing loaded
    await second.read(lastStationProvider.future);
    expect(second.read(resumeStationProvider), _kexp);
    expect(player.stationCalls, [
      _kexp,
    ], reason: 'only the first launch played');
  });

  test('an episode that plays after the station replaces it', () async {
    store.value = LastStation(_kexp, DateTime.now());
    final c = launch();
    await c.read(lastStationProvider.future);
    await player.play(_podcast, _episode);
    await settle();
    expect(store.value, isNull);
    expect(c.read(resumeStationProvider), isNull);
  });

  test('the same station reloading keeps one snapshot', () async {
    final c = launch();
    await c.read(lastStationProvider.future);
    await player.playStation(_kexp);
    await settle();
    final at = store.value!.playedAt;
    player.emit(player.state.copyWith(playing: false));
    await settle();
    expect(store.value!.playedAt, at);
  });

  test('no station ever: the episode stays (D49)', () async {
    items = [ContinueItem(_podcast, _episode, Duration.zero)];
    final c = launch();
    await c.read(lastStationProvider.future);
    expect(c.read(resumeStationProvider), isNull);
  });

  test('a station played after the episode wins; before it, loses', () async {
    final at = DateTime.utc(2026, 12, 16, 12);
    items = [ContinueItem(_podcast, _episode, Duration.zero, updatedAt: at)];
    store.value = LastStation(_kexp, at.add(const Duration(minutes: 1)));
    final newer = launch();
    await newer.read(lastStationProvider.future);
    expect(newer.read(resumeStationProvider), _kexp);

    store.value = LastStation(_kexp, at.subtract(const Duration(minutes: 1)));
    final older = launch();
    await older.read(lastStationProvider.future);
    expect(older.read(resumeStationProvider), isNull);
  });
}
