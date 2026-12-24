import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_radio.dart';
import '../data/player/episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, show;
import '../data/player/episode_audio_handler_radio_test.dart'
    show FakeRadioSource, st;

/// The known limit of the recent root (I58): only the shell's tracker writes
/// `last_station`, so the handler, which runs without the phone UI, never
/// records or clears it. A station played only from the car is not remembered
/// and the car offers the last episode.
void main() {
  test('the handler leaves the stored last station alone', () async {
    final player = FakeEpisodePlayer();
    final store = MemoryLastStationStore();
    final handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: FakeBrowseSource(BrowseData(subscriptions: [show])),
      radio: FakeRadioSource(),
      lastStation: store,
      browseDebounce: Duration.zero,
    );
    addTearDown(handler.dispose);
    await player.playStation(st(3));
    await player.play(show, show.episodes[0]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(store.value, isNull);
  });
}
