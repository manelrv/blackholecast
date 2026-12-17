import 'dart:async';

import 'package:blackholecast/data/radio/last_station_store.dart';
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
const _other = RadioStation(
  id: 'other',
  name: 'Other',
  streamUrl: 'https://radio.test/other',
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

  test('a station or a clear that arrives from elsewhere (a sync) replaces '
      'what is shown, in both directions', () async {
    final c = launch();
    await c.read(lastStationProvider.future);
    expect(c.read(resumeStationProvider), isNull);
    store.changedElsewhere(LastStation(_other, DateTime.now()));
    await settle();
    expect(c.read(resumeStationProvider), _other);
    store.changedElsewhere(null);
    await settle();
    expect(c.read(resumeStationProvider), isNull);
  });

  test('no station ever: the episode stays (D49)', () async {
    items = [ContinueItem(_podcast, _episode, Duration.zero)];
    final c = launch();
    await c.read(lastStationProvider.future);
    expect(c.read(resumeStationProvider), isNull);
  });

  test('a stored station wins over the Continue listening episode', () async {
    items = [ContinueItem(_podcast, _episode, Duration.zero)];
    store.value = LastStation(_kexp, DateTime.utc(2026, 12, 16, 12));
    final c = launch();
    await c.read(lastStationProvider.future);
    expect(c.read(resumeStationProvider), _kexp);
  });

  for (final last in [null, _other]) {
    test(
      'station, episode, then ${last?.id} while the first read is pending',
      () async {
        final gated = _GatedStore();
        final c = ProviderContainer(
          overrides: [
            episodePlayerProvider.overrideWithValue(player),
            lastStationStoreProvider.overrideWithValue(gated),
          ],
        );
        addTearDown(c.dispose);
        c.read(lastStationTrackerProvider);
        await player.playStation(_kexp);
        await player.play(_podcast, _episode);
        if (last != null) await player.playStation(last);
        await settle();
        expect(gated.actions, isEmpty);
        gated.ready.complete(null);
        await settle();
        expect(gated.value?.station, last);
        expect(gated.actions, ['kexp', 'clear', ?last?.id]);
      },
    );
  }
}

class _GatedStore implements LastStationStore {
  final ready = Completer<LastStation?>();
  LastStation? value;
  final actions = <String>[];

  @override
  Future<LastStation?> read() => ready.future;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<void> write(LastStation last) async {
    actions.add(last.station.id);
    value = last;
  }

  @override
  Future<void> clear() async {
    actions.add('clear');
    value = null;
  }
}
