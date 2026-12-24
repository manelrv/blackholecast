import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import 'episode_audio_handler_browse_test.dart' show FakeBrowseSource, show;
import 'episode_audio_handler_radio_test.dart' show FakeRadioSource;

final data = BrowseData(
  subscriptions: [show],
  started: [
    StartedEpisode(EpisodeRef(show.feedUrl, '2'), const Duration(seconds: 137)),
  ],
);

class GatedLastStationStore extends NoLastStationStore {
  bool hold = false;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<LastStation?> read() async {
    if (hold) {
      entered.complete();
      await release.future;
    }
    return null;
  }
}

void main() {
  test('episode resume does not wait on a last-station read', () async {
    final player = FakeEpisodePlayer();
    final store = GatedLastStationStore();
    final handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: FakeBrowseSource(data),
      radio: FakeRadioSource(),
      lastStation: store,
    );
    addTearDown(player.dispose);
    addTearDown(handler.dispose);

    await handler.getChildren(audio.AudioService.recentRootId);
    store.hold = true;
    final carPlay = handler.play();
    await Future.any([carPlay, store.entered.future]);
    await player.play(show, show.episodes.singleWhere((e) => e.guid == '3'));
    store.release.complete();
    await carPlay;

    expect(player.state.episode?.guid, '3');
  });

  test('ordinary browse updates do not enable cold Play', () async {
    final player = FakeEpisodePlayer();
    final source = FakeBrowseSource(data);
    final handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: source,
      browseDebounce: Duration.zero,
    );
    addTearDown(player.dispose);
    addTearDown(handler.dispose);

    final tab = browseTabId(BrowseTab.continueListening);
    final subscription = handler.subscribeToChildren(tab).listen((_) {});
    addTearDown(subscription.cancel);
    await handler.getChildren(tab);
    final reads = source.loads;
    source.change(data);
    await pumpEventQueue();
    expect(source.loads, greaterThan(reads));

    await handler.play();
    expect(player.playCalls, isEmpty);
  });
}
