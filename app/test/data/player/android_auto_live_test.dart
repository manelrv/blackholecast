import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import 'episode_audio_handler_browse_test.dart' show FakeBrowseSource, show;
import 'episode_audio_handler_radio_test.dart'
    show FakeRadioSource, st, strings;

/// Android Auto findings of the device check (live-radio L49): a station's
/// Now Playing draws no progress bar, and its rows in the Library carry the
/// subtitle ("En directo" or the stream's title).
void main() {
  const station = RadioStation(
    id: 'uuid-1',
    name: 'Radio Uno',
    streamUrl: 'https://live.test/uno',
  );
  const unknown = Duration(milliseconds: -1);

  PlaybackState live() {
    final (podcast, episode) = liveItemOf(station);
    return PlaybackState(
      podcast: podcast,
      episode: episode,
      station: station,
      playing: true,
      streaming: true,
    );
  }

  group('playbackStateFor with an unknown live position', () {
    test('a station publishes PLAYBACK_POSITION_UNKNOWN (-1)', () {
      final s = playbackStateFor(live(), liveUnknownPosition: true);
      expect(s.updatePosition, unknown);
      expect(s.systemActions, isEmpty);
      expect(s.controls, [audio.MediaControl.pause]);
      expect(s.playing, isTrue);
      expect(s.processingState, audio.AudioProcessingState.ready);
    });

    test('a podcast keeps its position and actions', () {
      final (podcast, episode) = (show, show.episodes.first);
      final state = PlaybackState(
        podcast: podcast,
        episode: episode,
        playing: true,
        position: const Duration(seconds: 42),
      );
      final plain = playbackStateFor(state);
      final flagged = playbackStateFor(state, liveUnknownPosition: true);
      expect(flagged.updatePosition, const Duration(seconds: 42));
      expect(flagged.systemActions, plain.systemActions);
      expect(flagged.controls.length, plain.controls.length);
    });
  });

  group('the handler with a station', () {
    late FakeEpisodePlayer player;
    late EpisodeAudioHandler handler;

    Future<void> setUpHandler({required bool unknown}) async {
      player = FakeEpisodePlayer();
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        liveUnknownPosition: unknown,
      );
      await player.playStation(station);
      await pumpEventQueue();
    }

    tearDown(() => handler.dispose());

    test('the session has no position, duration or seek', () async {
      await setUpHandler(unknown: true);
      expect(handler.playbackState.value.updatePosition, unknown);
      expect(handler.playbackState.value.systemActions, isEmpty);
      expect(handler.mediaItem.value!.duration, isNull);
    });

    test('player ticks publish nothing more', () async {
      await setUpHandler(unknown: true);
      var published = 0;
      final sub = handler.playbackState.skip(1).listen((_) => published++);
      for (var i = 1; i <= 5; i++) {
        player.emit(player.state.copyWith(position: Duration(seconds: i * 3)));
      }
      await pumpEventQueue();
      await sub.cancel();
      expect(published, 0);
    });

    test('without the flag the position stays zero (iOS)', () async {
      await setUpHandler(unknown: false);
      expect(handler.playbackState.value.updatePosition, Duration.zero);
    });
  });

  group('the car Library rows of stations', () {
    late FakeEpisodePlayer player;
    late EpisodeAudioHandler handler;
    late FakeRadioSource radio;
    final libraryId = browseTabId(BrowseTab.library);

    setUp(() {
      player = FakeEpisodePlayer();
      radio = FakeRadioSource()..favs = [st(1), st(2)];
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        browse: FakeBrowseSource(BrowseData(subscriptions: [show])),
        radio: radio,
        browseStrings: () => strings,
        browseDebounce: Duration.zero,
      );
    });
    tearDown(() => handler.dispose());

    test('carry the subtitle where Android Auto reads it', () async {
      final items = await handler.getChildren(libraryId);
      // Android Auto shows MediaMetadataCompat's description subtitle: with
      // no display title that is the artist line, not displaySubtitle.
      expect(items[0].artist, 'En directo');
      expect(items[0].displaySubtitle, 'En directo');
      expect(items[1].artist, 'En directo');
    });

    test('the playing station shows its stream title', () async {
      await handler.playFromMediaId(radioMediaId('id-1'));
      player.emit(player.state.copyWith(liveTitle: 'Artist - Song'));
      final items = await handler.getChildren(libraryId);
      expect(items[0].artist, 'Artist - Song');
      expect(items[0].displaySubtitle, 'Artist - Song');
      expect(items[1].artist, 'En directo');
    });

    test('featured and all-stations rows too', () async {
      radio.feat = [st(7)];
      radio.favs = [for (var i = 1; i <= 7; i++) st(i)];
      final featured = await handler.getChildren(browseFeaturedId);
      expect(featured.single.artist, 'En directo');
      final all = await handler.getChildren(browseAllStationsId);
      expect(all.every((i) => i.artist == 'En directo'), isTrue);
    });

    test('podcast rows are unchanged', () async {
      final items = await handler.getChildren(libraryId);
      final podcast = items.firstWhere((i) => i.title == 'Show');
      expect(podcast.artist, isNull);
      expect(podcast.album, isNull);
      expect(podcast.displaySubtitle, '3 episodes');
      final episodes = await handler.getChildren(podcast.id);
      expect(episodes.first.artist, 'Show');
      expect(episodes.first.album, 'Show');
      expect(episodes.first.displaySubtitle, 'Show');
    });
  });
}
