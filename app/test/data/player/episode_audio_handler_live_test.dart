import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_playback_settings_repository.dart';

/// What the lock screen, the notification and the car show for a station
/// (S4.6): the station name over the stream's own title or "Live", no
/// progress, no skip, seek or speed controls.
void main() {
  const station = RadioStation(
    id: 'uuid-1',
    name: 'Radio Uno',
    streamUrl: 'https://live.test/uno?token=SECRET',
    favicon: 'https://live.test/uno.png',
  );

  PlaybackState live({
    String? title,
    bool playing = true,
    bool loading = false,
    bool waiting = false,
    Object? error,
  }) {
    final (podcast, episode) = liveItemOf(station);
    return PlaybackState(
      podcast: podcast,
      episode: episode,
      station: station,
      liveTitle: title,
      playing: playing,
      loading: loading,
      waitingForNetwork: waiting,
      error: error,
      streaming: true,
    );
  }

  group('mediaItemFor a station', () {
    test('the name is the title, "Live" the line under it', () {
      final item = mediaItemFor(live())!;
      expect(item.title, 'Radio Uno');
      expect(item.artist, 'Live');
      expect(item.album, isNull);
      expect(item.duration, isNull);
      expect(item.artUri, Uri.parse('https://live.test/uno.png'));
    });

    test('the stream title is the line under the name', () {
      final item = mediaItemFor(live(title: 'Artist - Song'))!;
      expect(item.title, 'Radio Uno');
      expect(item.artist, 'Artist - Song');
    });

    test('the fallback is the label it is given (the device language)', () {
      expect(
        mediaItemFor(live(), liveLabel: 'En directo')!.artist,
        'En directo',
      );
    });

    test('the id is the station and carries no URL or token', () {
      final item = mediaItemFor(live())!;
      expect(item.id, radioMediaId('uuid-1'));
      expect(item.id, isNot(contains('SECRET')));
    });

    test('a station without a logo has no art', () {
      const bare = RadioStation(
        id: 'x',
        name: 'X',
        streamUrl: 'https://live.test/x',
      );
      final (podcast, episode) = liveItemOf(bare);
      final item = mediaItemFor(
        PlaybackState(podcast: podcast, episode: episode, station: bare),
      )!;
      expect(item.artUri, isNull);
    });
  });

  group('playbackStateFor a station', () {
    test('only play or pause: no skip, seek, speed or queue', () {
      final playing = playbackStateFor(
        live(),
        nextControl: true,
        bookmarkControl: true,
        speedControl: true,
        queueControl: true,
      );
      expect(playing.controls, [audio.MediaControl.pause]);
      expect(playing.systemActions, isEmpty);
      expect(playing.androidCompactActionIndices, [0]);
      expect(playing.updatePosition, Duration.zero);
      expect(playing.speed, 1.0);
      expect(playing.playing, isTrue);
      expect(playing.processingState, audio.AudioProcessingState.ready);

      final paused = playbackStateFor(live(playing: false));
      expect(paused.controls, [audio.MediaControl.play]);
      expect(paused.playing, isFalse);
    });

    test('loading and reconnecting are buffering, not an error', () {
      expect(
        playbackStateFor(live(loading: true)).processingState,
        audio.AudioProcessingState.loading,
      );
      final waiting = playbackStateFor(live(waiting: true, loading: true));
      expect(waiting.processingState, audio.AudioProcessingState.buffering);
      expect(waiting.playing, isTrue);
      expect(waiting.errorMessage, isNull);
    });

    test('the error state shows once the attempts are used up', () {
      final failed = playbackStateFor(
        live(playing: false, error: const AudioConnectionLost()),
      );
      expect(failed.processingState, audio.AudioProcessingState.error);
      expect(failed.playing, isFalse);
      expect(failed.errorMessage, isNotNull);
    });
  });

  group('the handler with a station', () {
    late FakeEpisodePlayer player;
    late EpisodeAudioHandler handler;

    setUp(() async {
      player = FakeEpisodePlayer();
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        settings: FakePlaybackSettingsRepository(),
        browseStrings: () => const BrowseStrings(
          upNext: 'Up Next',
          continueListening: 'Continue',
          library: 'Library',
          lists: 'Lists',
          episodeCount: _count,
          live: 'En directo',
        ),
      );
      await player.playStation(station);
      await pumpEventQueue();
    });
    tearDown(() => handler.dispose());

    test(
      'the media item says "En directo" until the stream has a title',
      () async {
        expect(handler.mediaItem.value!.title, 'Radio Uno');
        expect(handler.mediaItem.value!.artist, 'En directo');

        player.emit(player.state.copyWith(liveTitle: 'Artist - Song'));
        await pumpEventQueue();
        expect(handler.mediaItem.value!.title, 'Radio Uno');
        expect(handler.mediaItem.value!.artist, 'Artist - Song');

        player.emit(player.state.copyWith(clearLiveTitle: true));
        await pumpEventQueue();
        expect(handler.mediaItem.value!.artist, 'En directo');
      },
    );

    test('rewind, fast-forward, skip and seek do nothing', () async {
      await handler.rewind();
      await handler.fastForward();
      await handler.skipToNext();
      await handler.skipToPrevious();
      await handler.click(audio.MediaButton.next);
      await handler.click(audio.MediaButton.previous);
      await handler.customAction(nextEpisodeActionName);
      await handler.customAction(speedActionName);
      await handler.customAction(bookmarkActionName);
      expect(player.seekCalls, isEmpty);
      expect(player.speedCalls, isEmpty);
      expect(player.stationCalls, hasLength(1));
      expect(player.playCalls, isEmpty);
    });

    test('play and pause go to the player', () async {
      await handler.pause();
      expect(player.pauseCalls, 1);
      await handler.play();
      expect(player.resumeCalls, 1);
    });

    test('there is no podcast to open from the car', () {
      expect(handler.nowPlayingPodcast, isNull);
    });
  });
}

String _count(int n) => '$n';
