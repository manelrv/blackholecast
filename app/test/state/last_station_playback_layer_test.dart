import 'package:blackholecast/domain/episode_player.dart';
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

/// With the audio handler recording the last station (it runs without the
/// phone UI, I58), the shell tracker only keeps the in-memory state: nothing
/// is written twice.
void main() {
  late FakeEpisodePlayer player;
  late MemoryLastStationStore store;

  Future<ProviderContainer> launch({required bool handlerRecords}) async {
    final c = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        lastStationStoreProvider.overrideWithValue(store),
        playbackRecordsLastStationProvider.overrideWithValue(handlerRecords),
      ],
    );
    addTearDown(c.dispose);
    c.read(lastStationTrackerProvider);
    await c.read(lastStationProvider.future);
    return c;
  }

  setUp(() {
    player = FakeEpisodePlayer();
    store = MemoryLastStationStore();
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('by default the tracker writes the station', () async {
    await launch(handlerRecords: false);
    await player.playStation(_kexp);
    await settle();
    expect(store.value!.station, _kexp);
  });

  test('when the handler records, the tracker keeps state only', () async {
    final c = await launch(handlerRecords: true);
    await player.playStation(_kexp);
    await settle();
    expect(store.value, isNull);
    expect(c.read(resumeStationProvider), _kexp);
  });

  test('when the handler records, an episode clears the state only', () async {
    store.value = LastStation(_kexp, DateTime(2026));
    final c = await launch(handlerRecords: true);
    expect(c.read(resumeStationProvider), _kexp);
    await player.play(_podcast, _episode);
    await settle();
    expect(c.read(resumeStationProvider), isNull);
    expect(store.value, isNotNull, reason: 'the handler owns the stored clear');
  });

  group('LastStationObserver', () {
    PlaybackState station(int loadId) => PlaybackState(
      podcast: _podcast,
      episode: _episode,
      station: _kexp,
      loadId: loadId,
    );

    test('a new station load records it, the same load nothing', () {
      final observer = LastStationObserver(const PlaybackState());
      expect(observer.observe(station(1))!.station, _kexp);
      expect(observer.observe(station(1)), isNull);
    });

    test('an episode load after a station clears', () {
      final observer = LastStationObserver(station(1));
      final change = observer.observe(
        PlaybackState(podcast: _podcast, episode: _episode, loadId: 2),
      );
      expect(change, isNotNull);
      expect(change!.station, isNull);
    });

    test('an automatic reconnect of the same episode is no new load', () {
      final observer = LastStationObserver(const PlaybackState());
      observer.observe(
        PlaybackState(podcast: _podcast, episode: _episode, loadId: 1),
      );
      expect(
        observer.observe(
          PlaybackState(
            podcast: _podcast,
            episode: _episode,
            loadId: 2,
            waitingForNetwork: true,
          ),
        ),
        isNull,
      );
    });

    test('nothing loaded is no change', () {
      expect(
        LastStationObserver(const PlaybackState())
            .observe(const PlaybackState(loadId: 3)),
        isNull,
      );
    });
  });
}
