import 'dart:io';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_queue_repository.dart';

Duration s(int seconds) => Duration(seconds: seconds);

/// The Android "next episode" custom control.
bool isNextEpisodeControl(audio.MediaControl c) =>
    c.action == audio.MediaAction.custom &&
    c.customAction?.name == nextEpisodeActionName;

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
    test('the id and the art carry no guid, token or login', () {
      final item = mediaItemFor(
        PlaybackState(
          podcast: Podcast(
            feedUrl: Uri.parse('https://x.test/feed'),
            title: 'P',
            imageUrl: Uri.parse('https://x.test/c.png?X-Amz-Signature=abc'),
            episodes: const [],
          ),
          episode: Episode(
            guid: 'https://x.test/e?token=SECRET',
            title: 'E',
            enclosure: Enclosure(url: Uri.parse('https://x.test/e.mp3')),
          ),
        ),
      )!;
      expect(item.id, isNot(contains('SECRET')));
      expect(item.artUri, isNull);
    });

    test('nothing loaded has no media item', () {
      expect(mediaItemFor(PlaybackState.idle), isNull);
    });

    group('with chapters (S8)', () {
      final chapters = [
        const Chapter(start: Duration.zero, title: 'Intro'),
        const Chapter(start: Duration(minutes: 1), title: 'Interview'),
        const Chapter(start: Duration(minutes: 5), title: ''),
      ];

      PlaybackState at(Duration position, [List<Chapter>? list]) =>
          stateWith(position: position).copyWith(chapters: list ?? chapters);

      test('the title is the current chapter and the episode', () {
        final item = mediaItemFor(at(const Duration(minutes: 2)))!;
        expect(item.title, 'Interview \u2014 Episode title');
        expect(item.artist, 'Podcast title');
        expect(item.album, 'Podcast author');
        expect(item.id, browseEpisodeId(podcastWith().feedUrl, 'guid-1'));
      });

      test('the first chapter counts from the start', () {
        expect(
          mediaItemFor(at(Duration.zero))!.title,
          'Intro \u2014 Episode title',
        );
      });

      test(
        'a chapter without a title, or no chapter yet, shows the episode',
        () {
          expect(
            mediaItemFor(at(const Duration(minutes: 6)))!.title,
            'Episode title',
          );
          final late = [
            const Chapter(start: Duration(minutes: 3), title: 'Late'),
          ];
          expect(
            mediaItemFor(at(const Duration(minutes: 1), late))!.title,
            'Episode title',
          );
        },
      );

      test('without chapters nothing changes', () {
        expect(
          mediaItemFor(stateWith(position: s(100)))!.title,
          'Episode title',
        );
      });
    });

    test('maps id, title, album, artist, art and duration', () {
      final item = mediaItemFor(
        stateWith(
          episode: episodeWith(imageUrl: art),
          duration: const Duration(minutes: 42),
        ),
      )!;
      expect(item.id, browseEpisodeId(podcastWith().feedUrl, 'guid-1'));
      expect(item.title, 'Episode title');
      expect(item.artist, 'Podcast title');
      expect(item.album, 'Podcast author');
      expect(item.artUri, art);
      expect(item.duration, const Duration(minutes: 42));
    });

    group('clean title, album and artist (T8)', () {
      PlaybackState show({
        required String podcastTitle,
        String? author,
        required String episodeTitle,
        List<Chapter> chapters = const [],
      }) => PlaybackState(
        podcast: Podcast(
          feedUrl: Uri.parse('https://x.test/f'),
          title: podcastTitle,
          author: author,
        ),
        episode: Episode(
          guid: 'g',
          title: episodeTitle,
          enclosure: Enclosure(url: Uri.parse('https://cdn.test/e.mp3')),
        ),
        chapters: chapters,
      );

      test('a leading podcast name is dropped from the title', () {
        final item = mediaItemFor(
          show(
            podcastTitle: 'Batseñales',
            author: 'Batseñales',
            episodeTitle: "Batseñales - T04E31 ('Vengadores...')",
          ),
        )!;
        expect(item.title, "T04E31 ('Vengadores...')");
        expect(item.artist, 'Batseñales');
      });

      // The iPhone lock screen shows only the title and the artist, so the
      // artist is the podcast; the author goes to the album line.
      test('the podcast is the artist and a different author the album', () {
        final item = mediaItemFor(
          show(
            podcastTitle: 'Batseñales',
            author: 'Radio Nova',
            episodeTitle: 'Batseñales - T04E31',
          ),
        )!;
        expect(item.artist, 'Batseñales');
        expect(item.album, 'Radio Nova');
      });

      test('an author equal to the podcast title is not repeated', () {
        final item = mediaItemFor(
          show(
            podcastTitle: 'Batseñales',
            author: ' batseñales ',
            episodeTitle: 'T04E31',
          ),
        )!;
        expect(item.artist, 'Batseñales');
        expect(item.album, isNull);
      });

      test('an empty or missing author is no album', () {
        for (final author in [null, '', '  ']) {
          final item = mediaItemFor(
            show(podcastTitle: 'Show', author: author, episodeTitle: 'E'),
          )!;
          expect(item.artist, 'Show');
          expect(item.album, isNull, reason: 'author: "$author"');
        }
      });

      test(
        'the chapter rule keeps "Chapter \u2014 Episode" on the clean title',
        () {
          final item = mediaItemFor(
            show(
              podcastTitle: 'Batseñales',
              episodeTitle: 'Batseñales - T04E31',
              chapters: const [Chapter(start: Duration.zero, title: 'Intro')],
            ),
          )!;
          expect(item.title, 'Intro \u2014 T04E31');
        },
      );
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
        skipBackControl,
        audio.MediaControl.play,
        skipForwardControl,
      ]);
      expect(p.updatePosition, s(30));
      expect(p.speed, 1.0);
    });

    test('rewind and fast-forward show seek icons, not previous/next', () {
      // I37.2: audio_service's default icons are double triangles, read as
      // previous and next episode. Same actions, circular seek arrows.
      final controls = playbackStateFor(stateWith()).controls;
      expect(controls.first.action, audio.MediaAction.rewind);
      expect(controls.first.androidIcon, 'drawable/ic_notification_skip_back');
      expect(controls[2].action, audio.MediaAction.fastForward);
      expect(controls[2].androidIcon, 'drawable/ic_notification_skip_forward');
      for (final icon in ['skip_back', 'skip_forward']) {
        final file = File(
          'android/app/src/main/res/drawable/ic_notification_$icon.xml',
        );
        expect(file.existsSync(), isTrue, reason: file.path);
      }
    });

    test('reports the playback speed', () {
      expect(playbackStateFor(stateWith(speed: 1.5)).speed, 1.5);
      expect(playbackStateFor(PlaybackState.idle).speed, 1.0);
    });

    test('playing shows the pause button', () {
      final p = playbackStateFor(stateWith(playing: true));
      expect(p.playing, isTrue);
      expect(p.controls, [
        skipBackControl,
        audio.MediaControl.pause,
        skipForwardControl,
      ]);
    });

    test('system actions are seek, seekBackward, seekForward and setSpeed', () {
      final p = playbackStateFor(stateWith());
      expect(p.systemActions, {
        audio.MediaAction.seek,
        audio.MediaAction.seekBackward,
        audio.MediaAction.seekForward,
        audio.MediaAction.setSpeed,
      });
      expect(p.androidCompactActionIndices, [0, 1, 2]);
    });

    test('the next-track control comes after fast-forward when asked', () {
      final p = playbackStateFor(stateWith(), nextControl: true);
      expect(p.controls.take(3), [
        skipBackControl,
        audio.MediaControl.play,
        skipForwardControl,
      ]);
      expect(p.controls, hasLength(4));
      expect(isNextEpisodeControl(p.controls.last), isTrue);
      expect(p.controls, isNot(contains(audio.MediaControl.skipToNext)));
      expect(p.androidCompactActionIndices, [0, 1, 2]);
      expect(p.systemActions, playbackStateFor(stateWith()).systemActions);
    });

    test('no next-track control by default or when nothing is loaded', () {
      expect(
        playbackStateFor(stateWith()).controls.where(isNextEpisodeControl),
        isEmpty,
      );
      expect(
        playbackStateFor(PlaybackState.idle, nextControl: true).controls,
        isEmpty,
      );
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

    group('chapters on the lock screen (S8)', () {
      final chapters = [
        const Chapter(start: Duration.zero, title: 'Intro'),
        const Chapter(start: Duration(minutes: 1), title: 'Interview'),
      ];

      test(
        'the title follows the chapter, republished only when it changes',
        () async {
          final items = <audio.MediaItem?>[];
          final sub = handler.mediaItem.listen(items.add);
          await player.play(podcast, episode);
          player.emit(player.state.copyWith(chapters: chapters));
          await pumpEventQueue();
          expect(handler.mediaItem.value!.title, 'Intro \u2014 Episode title');
          final before = items.length;

          // Position moves inside the same chapter: no new media item.
          for (final seconds in [1, 5, 20, 40, 59]) {
            player.emit(player.state.copyWith(position: s(seconds)));
          }
          await pumpEventQueue();
          expect(items.length, before);

          player.emit(player.state.copyWith(position: s(61)));
          await pumpEventQueue();
          expect(
            handler.mediaItem.value!.title,
            'Interview \u2014 Episode title',
          );
          expect(items.length, before + 1);

          player.emit(player.state.copyWith(position: s(300)));
          await pumpEventQueue();
          expect(items.length, before + 1);
          await sub.cancel();
        },
      );

      test('a duration that becomes known is published', () async {
        await player.play(podcast, episodeWith());
        await pumpEventQueue();
        expect(handler.mediaItem.value!.duration, isNull);
        player.emit(
          player.state.copyWith(duration: const Duration(minutes: 9)),
        );
        await pumpEventQueue();
        expect(handler.mediaItem.value!.duration, const Duration(minutes: 9));
      });

      test('seeking back into an earlier chapter republishes it', () async {
        await player.play(podcast, episode);
        player.emit(player.state.copyWith(chapters: chapters, position: s(90)));
        await pumpEventQueue();
        expect(
          handler.mediaItem.value!.title,
          'Interview \u2014 Episode title',
        );
        player.emit(player.state.copyWith(position: s(2)));
        await pumpEventQueue();
        expect(handler.mediaItem.value!.title, 'Intro \u2014 Episode title');
      });
    });

    test(
      'publishes newly learned duration for an unchanged media id',
      () async {
        await player.play(podcast, episodeWith());
        await pumpEventQueue();
        expect(handler.mediaItem.value!.duration, isNull);
        player.emit(
          player.state.copyWith(duration: const Duration(minutes: 9)),
        );
        await pumpEventQueue();
        expect(handler.mediaItem.value!.duration, const Duration(minutes: 9));
      },
    );

    test('adopts a player that is already playing', () async {
      await player.play(podcast, episode);
      final late = EpisodeAudioHandler(player, flush: () async {});
      addTearDown(late.dispose);
      expect(
        late.mediaItem.value!.id,
        browseEpisodeId(podcastWith().feedUrl, 'guid-1'),
      );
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

    test('removing the app from recents pauses and flushes', () async {
      // I37.3: swiping the app away (or "close all") stops the sound, as a
      // force quit does on iOS. The position is saved like any stop.
      await player.play(podcast, episode);
      await handler.onTaskRemoved();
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

  group('EpisodeAudioHandler with a queue', () {
    late FakeEpisodePlayer player;
    late FakePlaybackSettingsRepository settings;
    late FakeQueueRepository queue;
    late SleepTimer sleep;
    late QueueAdvancer advancer;
    late EpisodeAudioHandler handler;
    final podcast = podcastWith();
    final episode = episodeWith(duration: const Duration(minutes: 10));
    final next = Episode(
      guid: 'next',
      title: 'Next one',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/n.mp3')),
    );
    final after = Episode(
      guid: 'after',
      title: 'After that',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/a.mp3')),
    );

    Future<void> build({
      HeadsetButtonsMode mode = HeadsetButtonsMode.skip,
      bool queued = true,
      bool nextControl = false,
    }) async {
      player = FakeEpisodePlayer();
      settings = FakePlaybackSettingsRepository(
        PlaybackSettings(headsetButtons: mode),
      );
      queue = FakeQueueRepository([
        if (queued) (podcast, next),
        if (queued) (podcast, after),
      ]);
      sleep = SleepTimer(player, flush: () async {});
      advancer = QueueAdvancer(
        player: player,
        queue: queue,
        settings: settings,
        sleepTimer: sleep,
        podcasts: FakePodcastRepository.new,
        states: FakeEpisodeStateRepository.new,
      );
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        settings: settings,
        queue: advancer,
        nextTrackControl: nextControl,
      );
      await player.play(podcast, episode);
      player.emit(player.state.copyWith(position: s(100)));
      await pumpEventQueue();
    }

    tearDown(() async {
      await handler.dispose();
      await advancer.dispose();
      await sleep.dispose();
    });

    List<String> queued() => [for (final e in queue.current) e.episode.guid];

    group('Android controls', () {
      bool hasNextControl() =>
          handler.playbackState.value.controls.any(isNextEpisodeControl);

      test(
        'a custom next-episode control shows while the queue has episodes',
        () async {
          await build(nextControl: true);
          expect(hasNextControl(), isTrue);
          expect(
            handler.playbackState.value.controls,
            isNot(contains(audio.MediaControl.skipToNext)),
          );
          expect(handler.playbackState.value.controls.take(3), [
            skipBackControl,
            audio.MediaControl.pause,
            skipForwardControl,
          ]);
        },
      );

      test('it disappears when the queue empties and returns', () async {
        await build(nextControl: true);
        await queue.clear();
        await pumpEventQueue();
        expect(hasNextControl(), isFalse);
        await queue.addLast(podcast, next);
        await pumpEventQueue();
        expect(hasNextControl(), isTrue);
      });

      test('an empty queue never shows it', () async {
        await build(nextControl: true, queued: false);
        expect(hasNextControl(), isFalse);
      });

      test(
        'without nextTrackControl (iOS) the controls stay as before',
        () async {
          await build();
          expect(handler.playbackState.value.controls, [
            skipBackControl,
            audio.MediaControl.pause,
            skipForwardControl,
          ]);
          expect(handler.playbackState.value.systemActions, {
            audio.MediaAction.seek,
            audio.MediaAction.seekBackward,
            audio.MediaAction.seekForward,
            audio.MediaAction.setSpeed,
          });
        },
      );

      test(
        'the custom action plays the next episode, whatever the mode',
        () async {
          await build(nextControl: true);
          await handler.customAction(nextEpisodeActionName);
          expect(player.state.episode!.guid, 'next');
          expect(player.seekCalls, isEmpty);
          expect(queued(), ['after']);
        },
      );

      test('the custom action with an empty queue does nothing', () async {
        await build(nextControl: true, queued: false);
        await handler.customAction(nextEpisodeActionName);
        expect(player.playCalls, hasLength(1));
        expect(player.seekCalls, isEmpty);
      });

      test('an unknown custom action is ignored', () async {
        await build(nextControl: true);
        await handler.customAction('other');
        expect(player.playCalls, hasLength(1));
        expect(queued(), ['next', 'after']);
      });

      test(
        'car / transport next and previous follow the mode (skip)',
        () async {
          await build(nextControl: true);
          await handler.skipToNext();
          expect(player.seekCalls.last, s(130));
          await handler.skipToPrevious();
          expect(player.seekCalls.last, s(115));
          expect(player.state.episode!.guid, 'guid-1');
          expect(queued(), ['next', 'after']);
        },
      );

      test('car / transport next changes episode in episode mode', () async {
        await build(nextControl: true, mode: HeadsetButtonsMode.episode);
        await handler.skipToNext();
        expect(player.state.episode!.guid, 'next');
        expect(queued(), ['after']);
        await handler.skipToPrevious();
        await pumpEventQueue();
        expect(player.state.episode!.guid, 'guid-1');
        expect(player.seekCalls, isEmpty);
        expect(queued(), ['next', 'after']);
      });
    });

    group('headset buttons: skip seconds (default)', () {
      test('next and previous skip, even with a queue', () async {
        await build();
        await handler.click(audio.MediaButton.next);
        expect(player.seekCalls.last, s(130));
        await handler.click(audio.MediaButton.previous);
        expect(player.seekCalls.last, s(115));
        expect(queued(), ['next', 'after']);
        expect(player.state.episode!.guid, 'guid-1');
      });

      test('skipToPrevious skips back; skipToNext skips ahead when the queue is empty', () async {
        await build(queued: false);
        await handler.skipToPrevious();
        expect(player.seekCalls.last, s(85));
        await handler.skipToNext();
        expect(player.seekCalls.last, s(115));
      });
    });

    group('headset buttons: change episode', () {
      test('next plays the next queued episode and removes it', () async {
        await build(mode: HeadsetButtonsMode.episode);
        await handler.click(audio.MediaButton.next);
        expect(player.state.episode!.guid, 'next');
        expect(queued(), ['after']);
        expect(player.seekCalls, isEmpty);
      });

      test('next with an empty queue does nothing', () async {
        await build(mode: HeadsetButtonsMode.episode, queued: false);
        await handler.click(audio.MediaButton.next);
        expect(player.state.episode!.guid, 'guid-1');
        expect(player.seekCalls, isEmpty);
        expect(player.playCalls, hasLength(1));
      });

      test('previous restarts the current episode after 30 s', () async {
        await build(mode: HeadsetButtonsMode.episode);
        await handler.click(audio.MediaButton.previous);
        expect(player.seekCalls, [Duration.zero]);
        expect(queued(), ['next', 'after']);
      });

      test('previous right after a next goes back and requeues it', () async {
        await build(mode: HeadsetButtonsMode.episode);
        await handler.click(audio.MediaButton.next);
        await pumpEventQueue();
        expect(player.state.episode!.guid, 'next');
        await handler.click(audio.MediaButton.previous);
        await pumpEventQueue();
        expect(player.state.episode!.guid, 'guid-1');
        expect(player.seekCalls, isEmpty);
        expect(queued(), ['next', 'after']);
      });

      test('skipToPrevious (lock screen, car) goes back too', () async {
        await build(mode: HeadsetButtonsMode.episode);
        await handler.skipToNext();
        await pumpEventQueue();
        await handler.skipToPrevious();
        await pumpEventQueue();
        expect(player.state.episode!.guid, 'guid-1');
        expect(queued(), ['next', 'after']);
      });

      test(
        'skip mode: previous still rewinds, even right after a next',
        () async {
          await build();
          await handler.customAction(nextEpisodeActionName);
          await pumpEventQueue();
          await handler.click(audio.MediaButton.previous);
          expect(player.state.episode!.guid, 'next');
          expect(player.seekCalls, [Duration.zero]);
        },
      );

      test(
        'skipToPrevious restarts; skipToNext with an empty queue does nothing',
        () async {
          await build(mode: HeadsetButtonsMode.episode, queued: false);
          await handler.skipToPrevious();
          expect(player.seekCalls, [Duration.zero]);
          await handler.skipToNext();
          expect(player.seekCalls, [Duration.zero]);
          expect(player.playCalls, hasLength(1));
        },
      );

      test('previous with nothing loaded does nothing', () async {
        await build(mode: HeadsetButtonsMode.episode);
        final idlePlayer = FakeEpisodePlayer();
        final idleSleep = SleepTimer(idlePlayer, flush: () async {});
        final idleAdvancer = QueueAdvancer(
          player: idlePlayer,
          queue: queue,
          settings: settings,
          sleepTimer: idleSleep,
          podcasts: FakePodcastRepository.new,
          states: FakeEpisodeStateRepository.new,
        );
        final idle = EpisodeAudioHandler(
          idlePlayer,
          flush: () async {},
          settings: settings,
          queue: idleAdvancer,
        );
        addTearDown(() async {
          await idle.dispose();
          await idleAdvancer.dispose();
          await idleSleep.dispose();
        });
        await idle.click(audio.MediaButton.previous);
        expect(idlePlayer.seekCalls, isEmpty);
        expect(idlePlayer.playCalls, isEmpty);
      });

      test('the mode is read at each press', () async {
        await build();
        await handler.click(audio.MediaButton.next);
        expect(player.seekCalls.last, s(130));
        await settings.setHeadsetButtons(HeadsetButtonsMode.episode);
        await handler.click(audio.MediaButton.next);
        expect(player.state.episode!.guid, 'next');
        await settings.setHeadsetButtons(HeadsetButtonsMode.skip);
        player.emit(player.state.copyWith(position: s(10)));
        await handler.click(audio.MediaButton.next);
        expect(player.seekCalls.last, s(40));
      });

      test('a failing queue does not throw to the system', () async {
        await build(mode: HeadsetButtonsMode.episode);
        queue.error = StateError('db');
        await handler.click(audio.MediaButton.next);
        expect(player.state.episode!.guid, 'guid-1');
      });

      test('play/pause click is unaffected by the mode', () async {
        await build(mode: HeadsetButtonsMode.episode);
        await handler.click();
        expect(player.pauseCalls, 1);
      });
    });
  });

  group('EpisodeAudioHandler bookmark control (S4a)', () {
    late FakeEpisodePlayer player;
    late EpisodeAudioHandler handler;
    var bookmarked = 0;
    Object? failWith;

    Future<void> build({
      bool control = true,
      bool withCallback = true,
      bool load = true,
    }) async {
      bookmarked = 0;
      failWith = null;
      player = FakeEpisodePlayer();
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        bookmarkControl: control,
        onBookmark: withCallback
            ? () async {
                bookmarked++;
                if (failWith != null) throw failWith!;
              }
            : null,
      );
      if (load) {
        await player.play(podcastWith(), episodeWith());
        await pumpEventQueue();
      }
    }

    tearDown(() => handler.dispose());

    List<audio.MediaControl> controls() => handler.playbackState.value.controls;

    test('a custom Bookmark control is the last one while playing', () async {
      await build();
      expect(controls().take(3), [
        skipBackControl,
        audio.MediaControl.pause,
        skipForwardControl,
      ]);
      final last = controls().last;
      expect(last.action, audio.MediaAction.custom);
      expect(last.customAction?.name, bookmarkActionName);
      expect(last.label, 'Bookmark');
      expect(last.androidIcon, 'drawable/ic_bookmark_notification');
      expect(handler.playbackState.value.androidCompactActionIndices, [
        0,
        1,
        2,
      ]);
    });

    test('without the flag (iOS) the controls stay as before', () async {
      await build(control: false);
      expect(controls(), [
        skipBackControl,
        audio.MediaControl.pause,
        skipForwardControl,
      ]);
    });

    test('nothing loaded: no controls at all', () async {
      await build(load: false);
      expect(controls(), isEmpty);
    });

    test('the custom action saves one bookmark', () async {
      await build();
      await handler.customAction(bookmarkActionName);
      expect(bookmarked, 1);
    });

    test('a failing save never throws into the system', () async {
      await build();
      failWith = StateError('refused');
      await handler.customAction(bookmarkActionName);
      expect(bookmarked, 1);
    });

    test('without a callback or with another name nothing happens', () async {
      await build(withCallback: false);
      await handler.customAction(bookmarkActionName);
      await handler.customAction('other');
      expect(bookmarked, 0);
    });

    test('the next-episode action still works next to it', () async {
      await build();
      await handler.customAction(nextEpisodeActionName);
      expect(bookmarked, 0);
    });
  });

  group('playbackState publishing (S10)', () {
    final podcast = podcastWith();
    final episode = episodeWith(duration: const Duration(minutes: 10));

    /// Runs [body] with a handler whose playing episode is at 100 s, and
    /// counts what it published after that point.
    void scenario(
      void Function(
        FakeAsync async,
        FakeEpisodePlayer player,
        EpisodeAudioHandler handler,
        List<audio.PlaybackState> published,
      )
      body,
    ) {
      fakeAsync((async) {
        final player = FakeEpisodePlayer();
        final handler = EpisodeAudioHandler(player, flush: () async {});
        player.play(podcast, episode);
        player.emit(player.state.copyWith(position: s(100)));
        async.flushMicrotasks();
        final published = <audio.PlaybackState>[];
        final sub = handler.playbackState.skip(1).listen(published.add);
        body(async, player, handler, published);
        sub.cancel();
        handler.dispose();
        async.flushMicrotasks();
      });
    }

    /// Plays [seconds] at [speed] in 200 ms ticks, like the real player.
    void tick(
      FakeAsync async,
      FakeEpisodePlayer player,
      int seconds, {
      double speed = 1.0,
    }) {
      for (var i = 0; i < seconds * 5; i++) {
        async.elapse(const Duration(milliseconds: 200));
        player.emit(
          player.state.copyWith(
            position:
                player.state.position +
                Duration(milliseconds: (200 * speed).round()),
          ),
        );
      }
      async.flushMicrotasks();
    }

    test('steady ticks at 1x publish nothing', () {
      scenario((async, player, handler, published) {
        tick(async, player, 5);
        expect(published, isEmpty);
        expect(handler.playbackState.value.updatePosition, s(100));
      });
    });

    test('steady ticks at 1.5x publish nothing', () {
      scenario((async, player, handler, published) {
        player.emit(player.state.copyWith(speed: 1.5));
        async.flushMicrotasks();
        published.clear();
        tick(async, player, 5, speed: 1.5);
        expect(published, isEmpty);
      });
    });

    test('the published state keeps the notification moving by itself', () {
      scenario((async, player, handler, published) {
        tick(async, player, 5);
        expect(handler.playbackState.value.position, s(105));
      });
    });

    test('pause then play publish once each, with the right position', () {
      scenario((async, player, handler, published) {
        tick(async, player, 2);
        player.emit(player.state.copyWith(playing: false));
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(published.last.playing, isFalse);
        expect(published.last.updatePosition, s(102));
        player.emit(player.state.copyWith(playing: true));
        async.flushMicrotasks();
        expect(published, hasLength(2));
        expect(published.last.playing, isTrue);
      });
    });

    test('a seek publishes once, forward or back, playing or paused', () {
      scenario((async, player, handler, published) {
        player.emit(player.state.copyWith(position: s(160)));
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(published.last.updatePosition, s(160));
        player.emit(player.state.copyWith(position: s(40)));
        async.flushMicrotasks();
        expect(published, hasLength(2));
        player.emit(player.state.copyWith(playing: false));
        player.emit(player.state.copyWith(position: s(41)));
        async.flushMicrotasks();
        expect(published, hasLength(4));
        expect(published.last.updatePosition, s(41));
      });
    });

    test('a speed change publishes once', () {
      scenario((async, player, handler, published) {
        player.emit(player.state.copyWith(speed: 2.0));
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(published.last.speed, 2.0);
      });
    });

    test('a processing state change publishes once each', () {
      scenario((async, player, handler, published) {
        player.emit(player.state.copyWith(loading: true));
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(
          published.last.processingState,
          audio.AudioProcessingState.loading,
        );
        player.emit(player.state.copyWith(loading: false));
        async.flushMicrotasks();
        expect(published, hasLength(2));
        expect(
          published.last.processingState,
          audio.AudioProcessingState.ready,
        );
      });
    });

    test('an error publishes once', () {
      scenario((async, player, handler, published) {
        player.emit(player.state.copyWith(error: 'boom'));
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(published.last.errorMessage, contains('boom'));
      });
    });

    test('the next-control appearing publishes once', () {
      fakeAsync((async) {
        final player = FakeEpisodePlayer();
        final queue = FakeQueueRepository();
        final advancer = QueueAdvancer(
          player: player,
          queue: queue,
          settings: FakePlaybackSettingsRepository(),
          sleepTimer: SleepTimer(player, flush: () async {}),
          podcasts: FakePodcastRepository.new,
          states: FakeEpisodeStateRepository.new,
        );
        final handler = EpisodeAudioHandler(
          player,
          flush: () async {},
          queue: advancer,
          nextTrackControl: true,
        );
        player.play(podcast, episode);
        async.flushMicrotasks();
        final published = <audio.PlaybackState>[];
        final sub = handler.playbackState.skip(1).listen(published.add);
        expect(
          handler.playbackState.value.controls.any(isNextEpisodeControl),
          isFalse,
        );
        queue.addLast(podcast, episodeWith());
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(published.last.controls.any(isNextEpisodeControl), isTrue);
        tick(async, player, 3);
        expect(published, hasLength(1));
        sub.cancel();
        handler.dispose();
        advancer.dispose();
        async.flushMicrotasks();
      });
    });

    test('a new episode publishes once even at the same position', () {
      scenario((async, player, handler, published) {
        final other = Episode(
          guid: 'guid-2',
          title: 'Other',
          enclosure: Enclosure(url: Uri.parse('https://cdn.test/o.mp3')),
        );
        player.emit(player.state.copyWith(episode: other, position: s(100)));
        async.flushMicrotasks();
        expect(published, hasLength(1));
      });
    });

    test('a drift beyond one second publishes, within it does not', () {
      scenario((async, player, handler, published) {
        async.elapse(s(10));
        player.emit(player.state.copyWith(position: s(110)));
        async.flushMicrotasks();
        expect(published, isEmpty);
        async.elapse(s(10));
        player.emit(player.state.copyWith(position: s(121)));
        async.flushMicrotasks();
        expect(published, isEmpty);
        async.elapse(s(10));
        player.emit(player.state.copyWith(position: s(132)));
        async.flushMicrotasks();
        expect(published, hasLength(1));
        expect(published.last.updatePosition, s(132));
      });
    });
  });
}
