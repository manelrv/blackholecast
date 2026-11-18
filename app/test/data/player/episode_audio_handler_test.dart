import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_playback_settings_repository.dart';

Duration s(int seconds) => Duration(seconds: seconds);

final cover = Uri.parse('https://x.test/cover.png');
final art = Uri.parse('https://x.test/episode.png');

Podcast podcastWith() => Podcast(
  feedUrl: Uri.parse('https://x.test/f'),
  title: 'Podcast title',
  author: 'Podcast author',
  imageUrl: cover,
);

Episode episodeWith({Uri? imageUrl, Duration? duration}) => Episode(
  guid: 'guid-1',
  title: 'Episode title',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/e.mp3')),
  imageUrl: imageUrl,
  duration: duration,
);

PlaybackState stateWith({
  bool playing = false,
  bool loading = false,
  bool completed = false,
  Object? error,
  Duration position = Duration.zero,
  Duration? duration,
  Episode? episode,
  double speed = 1.0,
}) => PlaybackState(
  speed: speed,
  podcast: podcastWith(),
  episode: episode ?? episodeWith(),
  playing: playing,
  loading: loading,
  completed: completed,
  error: error,
  position: position,
  duration: duration,
);

void main() {
  group('mediaItemFor', () {
    test('nothing loaded has no media item', () {
      expect(mediaItemFor(PlaybackState.idle), isNull);
    });

    test('maps id, title, album, artist, art and duration', () {
      final item = mediaItemFor(
        stateWith(
          episode: episodeWith(imageUrl: art),
          duration: const Duration(minutes: 42),
        ),
      )!;
      expect(item.id, 'https://cdn.test/e.mp3');
      expect(item.title, 'Episode title');
      expect(item.album, 'Podcast title');
      expect(item.artist, 'Podcast author');
      expect(item.artUri, art);
      expect(item.duration, const Duration(minutes: 42));
    });

    test('art falls back to the podcast cover; duration may be unknown', () {
      final item = mediaItemFor(stateWith())!;
      expect(item.artUri, cover);
      expect(item.duration, isNull);
    });
  });

  group('playbackStateFor', () {
    test('nothing loaded is idle with no controls', () {
      final p = playbackStateFor(PlaybackState.idle);
      expect(p.processingState, audio.AudioProcessingState.idle);
      expect(p.playing, isFalse);
      expect(p.controls, isEmpty);
    });

    test('paused ready: play button, rewind and fast-forward', () {
      final p = playbackStateFor(stateWith(position: s(30)));
      expect(p.processingState, audio.AudioProcessingState.ready);
      expect(p.playing, isFalse);
      expect(p.controls, [
        audio.MediaControl.rewind,
        audio.MediaControl.play,
        audio.MediaControl.fastForward,
      ]);
      expect(p.updatePosition, s(30));
      expect(p.speed, 1.0);
    });

    test('reports the playback speed', () {
      expect(playbackStateFor(stateWith(speed: 1.5)).speed, 1.5);
      expect(playbackStateFor(PlaybackState.idle).speed, 1.0);
    });

    test('playing shows the pause button', () {
      final p = playbackStateFor(stateWith(playing: true));
      expect(p.playing, isTrue);
      expect(p.controls, [
        audio.MediaControl.rewind,
        audio.MediaControl.pause,
        audio.MediaControl.fastForward,
      ]);
    });

    test('system actions are seek, seekBackward and seekForward', () {
      final p = playbackStateFor(stateWith());
      expect(p.systemActions, {
        audio.MediaAction.seek,
        audio.MediaAction.seekBackward,
        audio.MediaAction.seekForward,
      });
      expect(p.androidCompactActionIndices, [0, 1, 2]);
    });

    test('loading, completed and error map their processing state', () {
      expect(
        playbackStateFor(stateWith(loading: true, playing: true)),
        isA<audio.PlaybackState>()
            .having(
              (p) => p.processingState,
              'processing',
              audio.AudioProcessingState.loading,
            )
            .having((p) => p.playing, 'playing', isTrue),
      );
      expect(
        playbackStateFor(stateWith(completed: true)).processingState,
        audio.AudioProcessingState.completed,
      );
      final failed = playbackStateFor(stateWith(error: 'nope'));
      expect(failed.processingState, audio.AudioProcessingState.error);
      expect(failed.errorMessage, 'nope');
      expect(failed.playing, isFalse);
    });
  });

  group('EpisodeAudioHandler', () {
    late FakeEpisodePlayer player;
    late EpisodeAudioHandler handler;
    var flushes = 0;
    final podcast = podcastWith();
    final episode = episodeWith(duration: const Duration(minutes: 10));

    setUp(() {
      flushes = 0;
      player = FakeEpisodePlayer();
      handler = EpisodeAudioHandler(player, flush: () async => flushes++);
    });
    tearDown(() => handler.dispose());

    test('starts idle with no media item', () {
      expect(handler.mediaItem.value, isNull);
      expect(
        handler.playbackState.value.processingState,
        audio.AudioProcessingState.idle,
      );
    });

    test(
      'publishes media item and playback state as the player moves',
      () async {
        await player.play(podcast, episode);
        await pumpEventQueue();
        expect(handler.mediaItem.value!.title, 'Episode title');
        expect(handler.mediaItem.value!.duration, const Duration(minutes: 10));
        expect(handler.playbackState.value.playing, isTrue);

        player.emit(player.state.copyWith(position: s(12)));
        await pumpEventQueue();
        expect(handler.playbackState.value.updatePosition, s(12));
      },
    );

    test('adopts a player that is already playing', () async {
      await player.play(podcast, episode);
      final late = EpisodeAudioHandler(player, flush: () async {});
      addTearDown(late.dispose);
      expect(late.mediaItem.value!.id, 'https://cdn.test/e.mp3');
      expect(late.playbackState.value.playing, isTrue);
    });

    test('play resumes, pause pauses', () async {
      await player.play(podcast, episode);
      await handler.pause();
      expect(player.pauseCalls, 1);
      await handler.play();
      expect(player.resumeCalls, 1);
    });

    test('play with nothing loaded does nothing', () async {
      await handler.play();
      expect(player.resumeCalls, 0);
    });

    test('seek delegates', () async {
      await player.play(podcast, episode);
      await handler.seek(s(77));
      expect(player.seekCalls, [s(77)]);
    });

    test('rewind goes back 15 s, fastForward ahead 30 s', () async {
      await player.play(podcast, episode);
      player.emit(player.state.copyWith(position: s(100)));
      await handler.rewind();
      expect(player.seekCalls.last, s(85));
      await handler.fastForward();
      expect(player.seekCalls.last, s(115));
    });

    test('skipToPrevious is -15 s and skipToNext +30 s', () async {
      await player.play(podcast, episode);
      player.emit(player.state.copyWith(position: s(100)));
      await handler.skipToPrevious();
      expect(player.seekCalls.last, s(85));
      await handler.skipToNext();
      expect(player.seekCalls.last, s(115));
    });

    test('skips stay within 0..duration', () async {
      await player.play(podcast, episode);
      player.emit(player.state.copyWith(position: s(5)));
      await handler.rewind();
      expect(player.seekCalls.last, Duration.zero);
      player.emit(player.state.copyWith(position: s(590)));
      await handler.fastForward();
      expect(player.seekCalls.last, const Duration(minutes: 10));
    });

    test('skips with nothing loaded do nothing', () async {
      await handler.rewind();
      await handler.fastForward();
      expect(player.seekCalls, isEmpty);
    });

    test('stop pauses and flushes the position', () async {
      await player.play(podcast, episode);
      await handler.stop();
      expect(player.pauseCalls, 1);
      expect(flushes, 1);
    });

    test('headset click toggles play and pause', () async {
      await player.play(podcast, episode);
      await pumpEventQueue();
      await handler.click();
      expect(player.pauseCalls, 1);
      await pumpEventQueue();
      await handler.click();
      expect(player.resumeCalls, 1);
    });

    test('headset next and previous skip 30 s and 15 s', () async {
      await player.play(podcast, episode);
      player.emit(player.state.copyWith(position: s(100)));
      await pumpEventQueue();
      await handler.click(audio.MediaButton.next);
      expect(player.seekCalls.last, s(130));
      await handler.click(audio.MediaButton.previous);
      expect(player.seekCalls.last, s(115));
    });
  });

  group('EpisodeAudioHandler with configured skips', () {
    late FakeEpisodePlayer player;
    late FakePlaybackSettingsRepository settings;
    late EpisodeAudioHandler handler;
    final podcast = podcastWith();
    final episode = episodeWith(duration: const Duration(minutes: 10));

    setUp(() async {
      player = FakeEpisodePlayer();
      settings = FakePlaybackSettingsRepository(
        const PlaybackSettings(skipBack: 45, skipForward: 90),
      );
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        settings: settings,
      );
      await player.play(podcast, episode);
      player.emit(player.state.copyWith(position: s(300)));
    });
    tearDown(() => handler.dispose());

    test('rewind and fastForward use the configured seconds', () async {
      await handler.rewind();
      await handler.fastForward();
      expect(player.seekCalls, [s(255), s(345)]);
    });

    test('skipToPrevious and skipToNext use the configured seconds', () async {
      await handler.skipToPrevious();
      expect(player.seekCalls, [s(255)]);
      await handler.skipToNext();
      expect(player.seekCalls, [s(255), s(345)]);
    });

    test('a later change applies to the next skip', () async {
      await settings.setSkipBack(5);
      await settings.setSkipForward(10);
      await handler.rewind();
      await handler.fastForward();
      expect(player.seekCalls, [s(295), s(305)]);
    });

    test('default settings keep 15 s back and 30 s forward', () async {
      final plain = EpisodeAudioHandler(
        player,
        flush: () async {},
        settings: FakePlaybackSettingsRepository(),
      );
      addTearDown(plain.dispose);
      await plain.rewind();
      await plain.fastForward();
      expect(player.seekCalls, [s(285), s(315)]);
    });
  });
}
