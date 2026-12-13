import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_playback_settings_repository.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart'
    show playbackStateFor;
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/delete_after_listening.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_download_manager.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import 'just_audio_episode_player_test.dart' show ControlledAudio;

/// Per-podcast speed, intro and outro in the player (S10, S6).
void main() {
  late ControlledAudio audio;
  late FakePodcastPlaybackSettingsRepository settings;
  late FakeEpisodeStateRepository states;
  late JustAudioEpisodePlayer player;

  final alpha = Podcast(feedUrl: Uri.parse('https://a.test/feed'), title: 'A');
  final beta = Podcast(feedUrl: Uri.parse('https://b.test/feed'), title: 'B');
  Episode episodeOf(String id) => Episode(
    guid: id,
    title: id,
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
  );
  final one = episodeOf('one');
  final two = episodeOf('two');
  const tenMinutes = Duration(minutes: 10);

  setUp(() {
    audio = ControlledAudio()..dataOnLoad = true;
    settings = FakePodcastPlaybackSettingsRepository();
    states = FakeEpisodeStateRepository();
    player = JustAudioEpisodePlayer(
      audio: audio,
      states: states,
      podcastSettings: settings,
    );
    addTearDown(player.dispose);
  });

  /// Plays [episode] and completes its load, like the audio would.
  Future<void> start(
    Episode episode, {
    Podcast? of,
    Duration? duration = tenMinutes,
  }) async {
    final n = audio.setUrlCompleters.length;
    final f = player.play(of ?? alpha, episode);
    await pumpEventQueue();
    audio.setUrlCompleters[n].complete(duration);
    await f;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    if (duration != null) audio.durationCtl.add(duration);
    await pumpEventQueue();
  }

  Future<void> positionAt(Duration position) async {
    audio.positionCtl.add(position);
    await pumpEventQueue();
  }

  group('speed', () {
    test('the podcast speed applies when its episode loads', () async {
      settings.seed(alpha.feedUrl, const PodcastPlaybackSettings(speed: 1.8));
      await player.setSpeed(1.2);
      await start(one);
      expect(player.state.speed, 1.8);
      expect(audio.speeds.last, 1.8);
    });

    test('a podcast without a speed uses the global one', () async {
      await player.setSpeed(1.2);
      await start(one);
      expect(player.state.speed, 1.2);
      expect(audio.speeds, [1.2]);
    });

    test('the podcast speed does not leak into another podcast', () async {
      settings.seed(alpha.feedUrl, const PodcastPlaybackSettings(speed: 1.8));
      await player.setSpeed(1.2);
      await start(one);
      await start(two, of: beta);
      expect(player.state.speed, 1.2);
      expect(audio.speeds.last, 1.2);
    });

    test('changing the podcast speed while it plays applies at once', () async {
      await start(one);
      settings.seed(alpha.feedUrl, const PodcastPlaybackSettings(speed: 2.0));
      await pumpEventQueue();
      expect(player.state.speed, 2.0);
      expect(audio.speeds.last, 2.0);
    });

    test('clearing the podcast speed goes back to the global one', () async {
      settings.seed(alpha.feedUrl, const PodcastPlaybackSettings(speed: 2.0));
      await player.setSpeed(1.3);
      await start(one);
      await settings.setSpeed(alpha.feedUrl, null);
      await pumpEventQueue();
      expect(player.state.speed, 1.3);
      expect(audio.speeds.last, 1.3);
    });

    test('the global speed does not override the podcast speed while it '
        'plays, and is kept for later', () async {
      settings.seed(alpha.feedUrl, const PodcastPlaybackSettings(speed: 2.0));
      await start(one);
      final calls = audio.speeds.length;
      await player.setSpeed(1.4);
      expect(player.state.speed, 2.0);
      expect(audio.speeds, hasLength(calls));
      await settings.setSpeed(alpha.feedUrl, null);
      await pumpEventQueue();
      expect(player.state.speed, 1.4);
    });

    test('another podcast changing does not touch the playing one', () async {
      await start(one);
      settings.seed(beta.feedUrl, const PodcastPlaybackSettings(speed: 2.5));
      await pumpEventQueue();
      expect(player.state.speed, 1.0);
    });

    test('a failing settings read plays at the global speed', () async {
      final broken = JustAudioEpisodePlayer(
        audio: audio,
        podcastSettings: _BrokenSettings(),
      );
      addTearDown(broken.dispose);
      await broken.setSpeed(1.5);
      final f = broken.play(alpha, one);
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(null);
      await f;
      expect(broken.state.speed, 1.5);
      expect(broken.state.error, isNull);
      expect(audio.playCalls, 1);
    });

    test('a load superseded while the settings are read plays only the '
        'latest', () async {
      final slow = _SlowSettings();
      final p = JustAudioEpisodePlayer(audio: audio, podcastSettings: slow);
      addTearDown(p.dispose);
      final a = p.play(alpha, one);
      await pumpEventQueue();
      final b = p.play(beta, two);
      await pumpEventQueue();
      slow.release();
      await pumpEventQueue();
      expect(audio.setUrlCalls, ['https://cdn.test/two.mp3']);
      audio.setUrlCompleters.single.complete(null);
      await Future.wait([a, b]);
      expect(audio.playCalls, 1);
    });

    test(
      'stops watching a podcast when another loads and on dispose',
      () async {
        await start(one);
        expect(settings.activeWatchers, 1);
        await start(two, of: beta);
        expect(settings.activeWatchers, 1);
        await player.dispose();
        expect(settings.activeWatchers, 0);
      },
    );
  });

  test('over the drift repository: a stored speed and a later change '
      'apply', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = DriftPodcastPlaybackSettingsRepository(db);
    await repo.setSpeed(alpha.feedUrl, 1.6);
    final real = JustAudioEpisodePlayer(audio: audio, podcastSettings: repo);
    addTearDown(real.dispose);
    final f = real.play(alpha, one);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(null);
    await f;
    expect(real.state.speed, 1.6);
    await repo.setSpeed(alpha.feedUrl, 2.2);
    await pumpEventQueue();
    expect(real.state.speed, 2.2);
    expect(audio.speeds.last, 2.2);
  });

  group('L4 verifier probes', () {
    test('a saved position in the outro cannot start audio after '
        'completion', () async {
      const at = Duration(minutes: 9);
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 60),
      );
      states.seed(alpha.feedUrl, one.guid, const EpisodeState(position: at));

      final load = player.play(alpha, one);
      await pumpEventQueue();
      audio.durationCtl.add(tenMinutes);
      audio.positionCtl.add(at);
      audio.stateCtl.add(PlayerState(false, ProcessingState.ready));
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(tenMinutes);
      await load;
      await pumpEventQueue();

      expect(player.state.completed, isTrue);
      expect(audio.playCalls, 0);
    });

    test(
      'resume from inside a completed outro does not seek past the intro again',
      () async {
        settings.seed(
          alpha.feedUrl,
          const PodcastPlaybackSettings(
            skipIntroSeconds: 30,
            skipOutroSeconds: 60,
          ),
        );
        await start(one);
        await positionAt(const Duration(minutes: 9));
        expect(player.state.completed, isTrue);
        final seeks = audio.seekCalls.length;
        final resume = player.resume();
        await pumpEventQueue();
        audio.setUrlCompleters.last.complete(tenMinutes);
        await resume;
        expect(audio.seekCalls, hasLength(seeks));
      },
    );
  });

  group('L4 load settling', () {
    const outro60 = PodcastPlaybackSettings(skipOutroSeconds: 60);

    test('a saved position in the outro never starts audio when the load '
        'settles without a ready event', () async {
      settings.seed(alpha.feedUrl, outro60);
      states.seed(
        alpha.feedUrl,
        'one',
        const EpisodeState(position: Duration(minutes: 9, seconds: 30)),
      );
      final f = player.play(alpha, one);
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(tenMinutes);
      await f;
      await pumpEventQueue();
      expect(player.state.completed, isTrue);
      expect(player.state.playing, isFalse);
      expect(audio.playCalls, 0);
    });

    test('the feed duration alone never triggers the outro', () async {
      settings.seed(alpha.feedUrl, outro60);
      final listed = Episode(
        guid: 'listed',
        title: 'listed',
        enclosure: Enclosure(url: Uri.parse('https://cdn.test/listed.mp3')),
        duration: tenMinutes,
      );
      await start(listed, duration: null);
      await positionAt(const Duration(minutes: 9, seconds: 30));
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isTrue);
    });

    test(
      'the fit check uses the confirmed duration, not the feed one',
      () async {
        settings.seed(
          alpha.feedUrl,
          const PodcastPlaybackSettings(skipOutroSeconds: 180),
        );
        final listed = Episode(
          guid: 'listed',
          title: 'listed',
          enclosure: Enclosure(url: Uri.parse('https://cdn.test/listed.mp3')),
          duration: tenMinutes,
        );
        await start(listed, duration: const Duration(seconds: 90));
        await positionAt(const Duration(seconds: 60));
        expect(player.state.completed, isFalse, reason: 'real length is 90 s');
      },
    );
  });

  group('L5 source attempts', () {
    test('a failed local source duration cannot complete the stream', () async {
      final files = FakeLocalEpisodeFiles({
        (alpha.feedUrl, one.guid): '/local/one.mp3',
      });
      final local = JustAudioEpisodePlayer(
        audio: audio,
        states: states,
        localFiles: files,
        podcastSettings: settings,
      );
      addTearDown(local.dispose);
      final tracker = ListeningProgressTracker(local, states);
      addTearDown(tracker.dispose);
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 60),
      );
      states.seed(
        alpha.feedUrl,
        one.guid,
        const EpisodeState(position: Duration(minutes: 9, seconds: 30)),
      );

      final load = local.play(alpha, one);
      await pumpEventQueue();
      audio.durationCtl.add(tenMinutes);
      await pumpEventQueue();
      audio.setFilePathCompleters.single.completeError(
        PlayerException(1, 'corrupt', 0),
      );
      await pumpEventQueue();
      audio.durationCtl.add(null);
      audio.setUrlCompleters.single.complete(null);
      await load;
      await pumpEventQueue();

      expect(states.markPlayedCalls, isEmpty);
      expect(audio.playCalls, 1);
    });
  });

  group('L4 restart after an outro completion', () {
    test('resume from inside the outro restarts at 0 whatever was saved, '
        'with no intro seek', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(
          skipIntroSeconds: 30,
          skipOutroSeconds: 60,
        ),
      );
      await start(one);
      await positionAt(const Duration(minutes: 9));
      // The tracker's played write has not landed: the stored state still
      // holds a position inside the outro.
      states.seed(
        alpha.feedUrl,
        'one',
        const EpisodeState(position: Duration(minutes: 9, seconds: 30)),
      );
      final seeks = audio.seekCalls.length;
      final plays = audio.playCalls;
      final f = player.resume();
      await pumpEventQueue();
      audio.setUrlCompleters.last.complete(tenMinutes);
      await f;
      expect(audio.initialPositions.last ?? Duration.zero, Duration.zero);
      expect(audio.seekCalls, hasLength(seeks));
      expect(audio.playCalls, plays + 1);
      expect(player.state.completed, isFalse);
    });
  });

  group('L4 speed reconciliation', () {
    test('a deferred acknowledgement of an override cannot outlive its '
        'clearing: the global speed wins', () async {
      audio.holdSpeeds = true;
      settings.seed(alpha.feedUrl, const PodcastPlaybackSettings(speed: 2.0));
      final f = player.play(alpha, one);
      await pumpEventQueue();
      expect(audio.speeds, [2.0]);

      await settings.setSpeed(alpha.feedUrl, null);
      await pumpEventQueue();
      audio.speedGates[0].complete(); // the stale acknowledgement of 2.0
      await pumpEventQueue();
      expect(player.state.speed, isNot(2.0));
      expect(audio.speeds, [2.0, 1.0], reason: 'reconciled to the request');
      audio.speedGates[1].complete();
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(null);
      await f;
      await pumpEventQueue();

      expect(player.state.speed, 1.0);
      expect(playbackStateFor(player.state).speed, 0);
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      await pumpEventQueue();
      expect(playbackStateFor(player.state).speed, 1.0);
      expect(audio.speeds.last, 1.0);
    });

    test('platform writes are serialized and coalesce to the latest '
        'request', () async {
      audio.holdSpeeds = true;
      await start(one);
      final a = player.setSpeed(1.5);
      await pumpEventQueue();
      expect(audio.speeds, [1.5], reason: 'one in flight');
      final b = player.setSpeed(2.0);
      final c = player.setSpeed(1.2);
      await pumpEventQueue();
      expect(audio.speeds, [1.5], reason: 'the next waits for the ack');
      audio.speedGates[0].complete();
      await pumpEventQueue();
      expect(audio.speeds, [1.5, 1.2], reason: 'the latest request, once');
      expect(player.state.speed, isNot(1.5));
      audio.speedGates[1].complete();
      await Future.wait([a, b, c]);
      expect(player.state.speed, 1.2);
    });

    test('an acknowledgement from the previous load does not change the '
        'new one', () async {
      audio.holdSpeeds = true;
      await player
          .setSpeed(1.5)
          .timeout(const Duration(milliseconds: 1), onTimeout: () {});
      await pumpEventQueue();
      settings.seed(beta.feedUrl, const PodcastPlaybackSettings(speed: 2.5));
      final f = player.play(beta, two);
      await pumpEventQueue();
      audio.speedGates[0].complete(); // 1.5, requested before the load
      await pumpEventQueue();
      audio.speedGates.last.complete();
      await pumpEventQueue();
      audio.setUrlCompleters.last.complete(null);
      await f;
      expect(player.state.speed, 2.5);
    });
  });

  group('skip intro', () {
    const intro = PodcastPlaybackSettings(skipIntroSeconds: 30);

    test('an episode that starts from 0 seeks past the intro before '
        'playing', () async {
      settings.seed(alpha.feedUrl, intro);
      await start(one);
      expect(audio.seekCalls, [const Duration(seconds: 30)]);
      expect(player.state.position, const Duration(seconds: 30));
      expect(audio.playCalls, 1);
      expect(player.state.seekCount, 0, reason: 'not a user seek');
    });

    test('a played episode replays from 0 and skips the intro', () async {
      settings.seed(alpha.feedUrl, intro);
      states.seed(
        alpha.feedUrl,
        'one',
        EpisodeState(
          position: const Duration(minutes: 5),
          played: true,
          playedAt: DateTime.utc(2026),
        ),
      );
      await start(one);
      expect(audio.seekCalls, [const Duration(seconds: 30)]);
    });

    test('resuming a saved position never seeks to the intro', () async {
      settings.seed(alpha.feedUrl, intro);
      states.seed(
        alpha.feedUrl,
        'one',
        const EpisodeState(position: Duration(seconds: 10)),
      );
      await start(one);
      expect(audio.seekCalls, isEmpty);
      expect(audio.initialPositions, [const Duration(seconds: 10)]);
    });

    test('no intro means no seek', () async {
      await start(one);
      expect(audio.seekCalls, isEmpty);
    });

    test('another podcast is not affected', () async {
      settings.seed(alpha.feedUrl, intro);
      await start(two, of: beta);
      expect(audio.seekCalls, isEmpty);
    });

    test(
      'an intro that does not fit before the outro is not skipped',
      () async {
        settings.seed(
          alpha.feedUrl,
          const PodcastPlaybackSettings(
            skipIntroSeconds: 45,
            skipOutroSeconds: 60,
          ),
        );
        await start(one, duration: const Duration(seconds: 100)); // 45 >= 40
        expect(audio.seekCalls, isEmpty);
        await start(two, duration: const Duration(seconds: 106)); // 45 < 46
        expect(audio.seekCalls, [const Duration(seconds: 45)]);
      },
    );

    test('an intro as long as the episode is not skipped', () async {
      settings.seed(alpha.feedUrl, intro);
      await start(one, duration: const Duration(seconds: 30));
      expect(audio.seekCalls, isEmpty);
    });

    test('an unknown duration still skips the intro', () async {
      settings.seed(alpha.feedUrl, intro);
      await start(one, duration: null);
      expect(audio.seekCalls, [const Duration(seconds: 30)]);
    });

    test('changing the intro while it plays does not seek', () async {
      await start(one);
      settings.seed(alpha.feedUrl, intro);
      await pumpEventQueue();
      expect(audio.seekCalls, isEmpty);
    });

    test('a failing seek still plays the episode', () async {
      settings.seed(alpha.feedUrl, intro);
      audio.seekError = StateError('no seek');
      await start(one);
      expect(audio.playCalls, 1);
      expect(player.state.error, isNull);
    });

    test('a load superseded during the seek does not start', () async {
      settings.seed(alpha.feedUrl, intro);
      final a = player.play(alpha, one);
      await pumpEventQueue();
      final b = player.play(beta, two);
      await pumpEventQueue();
      audio.setUrlCompleters[0].complete(tenMinutes);
      await a;
      expect(audio.playCalls, 0);
      audio.setUrlCompleters[1].complete(tenMinutes);
      await b;
      expect(audio.playCalls, 1);
    });
  });

  group('skipped time (statistics)', () {
    test('the intro skip is reported in PlaybackState.skipped', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipIntroSeconds: 30),
      );
      await start(one);
      expect(player.state.skipped, const Duration(seconds: 30));
    });

    test('no skip setting reports nothing skipped', () async {
      await start(one);
      expect(player.state.skipped, Duration.zero);
    });

    test('the outro skip reports what was left of the episode', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 60),
      );
      await start(one);
      await positionAt(tenMinutes - const Duration(seconds: 60));
      expect(player.state.skipped, const Duration(seconds: 60));
      await positionAt(tenMinutes - const Duration(seconds: 59));
      expect(player.state.skipped, const Duration(seconds: 60), reason: 'once');
    });

    test('seeking into the outro reports only the rest', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 60),
      );
      await start(one);
      await player.seek(tenMinutes - const Duration(seconds: 10));
      expect(player.state.skipped, const Duration(seconds: 10));
    });

    test('another load starts again from zero', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipIntroSeconds: 30),
      );
      await start(one);
      await start(two, of: beta);
      expect(player.state.skipped, Duration.zero);
    });
  });

  group('skip outro', () {
    const outro = PodcastPlaybackSettings(skipOutroSeconds: 60);
    final tooEarly = tenMinutes - const Duration(seconds: 61);
    final atOutro = tenMinutes - const Duration(seconds: 60);

    test('reaching the last N seconds reports the episode completed', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      final seen = <PlaybackState>[];
      final sub = player.states.listen(seen.add);
      addTearDown(sub.cancel);
      await positionAt(tooEarly);
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isTrue);

      await positionAt(atOutro);
      expect(player.state.completed, isTrue);
      expect(player.state.playing, isFalse);
      expect(audio.pauseCalls, greaterThan(0), reason: 'audio stops');
      expect(player.state.episode, same(one));
      expect(seen.where((s) => s.completed), hasLength(1));
    });

    test('no outro, or an unknown duration, never completes early', () async {
      await start(one);
      await positionAt(tenMinutes);
      expect(player.state.completed, isFalse);

      settings.seed(alpha.feedUrl, outro);
      await start(two, duration: null);
      await positionAt(const Duration(hours: 5));
      expect(player.state.completed, isFalse);
    });

    test('the zone is the duration the player reports', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      audio.durationCtl.add(const Duration(minutes: 5));
      await pumpEventQueue();
      await positionAt(const Duration(minutes: 4));
      expect(player.state.completed, isTrue);
    });

    test(
      'raising the outro while playing inside the new zone completes',
      () async {
        await start(one);
        await positionAt(tenMinutes - const Duration(seconds: 30));
        expect(player.state.completed, isFalse);
        settings.seed(
          alpha.feedUrl,
          const PodcastPlaybackSettings(skipOutroSeconds: 45),
        );
        await pumpEventQueue();
        expect(player.state.completed, isTrue);
      },
    );

    test('seeking into the zone completes', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      await player.seek(tenMinutes - const Duration(seconds: 10));
      expect(player.state.completed, isTrue);
    });

    test('later audio events keep it completed', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      await positionAt(atOutro);
      audio.stateCtl.add(PlayerState(false, ProcessingState.ready));
      await pumpEventQueue();
      await positionAt(atOutro + const Duration(seconds: 1));
      expect(player.state.completed, isTrue);
      expect(player.state.playing, isFalse);
    });

    test('a natural end still completes the episode', () async {
      await start(one);
      audio.stateCtl.add(PlayerState(true, ProcessingState.completed));
      await pumpEventQueue();
      expect(player.state.completed, isTrue);
      expect(player.state.playing, isFalse);
    });

    test('playing it again starts over, from 0, with a new load', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      final firstLoad = player.state.loadId;
      await positionAt(atOutro);
      final f = player.resume();
      await pumpEventQueue();
      audio.setUrlCompleters.last.complete(tenMinutes);
      await f;
      expect(player.state.completed, isFalse);
      expect(player.state.loadId, greaterThan(firstLoad));
      expect(audio.setUrlCalls, hasLength(2));
    });

    test('resume without an outro completion keeps its old behavior', () async {
      await start(one);
      await player.pause();
      await player.resume();
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 2);
    });

    test('an outro that does not leave content after the intro is ignored '
        'for that episode', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 180),
      );
      await start(one, duration: const Duration(seconds: 90));
      expect(player.state.completed, isFalse, reason: 'not at load');
      await positionAt(const Duration(seconds: 45));
      await positionAt(const Duration(seconds: 90));
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isTrue);
      expect(states.markPlayedCalls, isEmpty);
    });

    test('the window needs duration > intro + outro', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(
          skipIntroSeconds: 30,
          skipOutroSeconds: 70,
        ),
      );
      await start(one, duration: const Duration(seconds: 100)); // equal
      await positionAt(const Duration(seconds: 99));
      expect(player.state.completed, isFalse);

      await start(two, duration: const Duration(seconds: 101));
      await positionAt(const Duration(seconds: 30));
      expect(player.state.completed, isFalse);
      await positionAt(const Duration(seconds: 31)); // 101 - 70
      expect(player.state.completed, isTrue);
    });

    test('a setting change that makes the outro not fit does not complete, '
        'and one that makes it fit does', () async {
      await start(one, duration: const Duration(seconds: 100));
      await positionAt(const Duration(seconds: 80));
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(
          skipIntroSeconds: 50,
          skipOutroSeconds: 50,
        ),
      );
      await pumpEventQueue();
      expect(player.state.completed, isFalse, reason: '100 <= 50 + 50');
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 50),
      );
      await pumpEventQueue();
      expect(player.state.completed, isTrue);
    });

    test('after an outro completion, seeking back and resuming plays from '
        'there as a new load, without the intro', () async {
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(
          skipIntroSeconds: 30,
          skipOutroSeconds: 60,
        ),
      );
      await start(one);
      await positionAt(atOutro);
      expect(player.state.completed, isTrue);
      final firstLoad = player.state.loadId;
      await player.seek(const Duration(minutes: 5));
      final seeks = audio.seekCalls.length;
      final f = player.resume();
      await pumpEventQueue();
      expect(player.state.position, const Duration(minutes: 5));
      audio.setUrlCompleters.last.complete(tenMinutes);
      await f;
      expect(audio.initialPositions.last, const Duration(minutes: 5));
      expect(audio.seekCalls, hasLength(seeks), reason: 'no intro seek');
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isTrue);
      expect(player.state.loadId, greaterThan(firstLoad));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.durationCtl.add(tenMinutes);
      await pumpEventQueue();
      await positionAt(atOutro);
      expect(player.state.completed, isTrue, reason: 'the outro still counts');
    });

    test('resuming while still inside the outro starts over from 0', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      await positionAt(atOutro);
      final f = player.resume();
      await pumpEventQueue();
      audio.setUrlCompleters.last.complete(tenMinutes);
      await f;
      expect(audio.initialPositions.last ?? Duration.zero, Duration.zero);
      expect(player.state.completed, isFalse);
    });

    test('a new episode is not completed by the old one', () async {
      settings.seed(alpha.feedUrl, outro);
      await start(one);
      await positionAt(atOutro);
      await start(two, of: beta);
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isTrue);
    });
  });

  group('the same path as a natural end', () {
    late FakeQueueRepository queue;
    late ListeningProgressTracker tracker;
    late SleepTimer timer;
    late QueueAdvancer advancer;
    late FakeDownloadManager downloads;
    late DeleteAfterListening deleter;

    setUp(() {
      queue = FakeQueueRepository([(alpha, two)]);
      tracker = ListeningProgressTracker(player, states);
      timer = SleepTimer(player, flush: tracker.flush);
      advancer = QueueAdvancer(
        player: player,
        queue: queue,
        settings: FakePlaybackSettingsRepository(),
        sleepTimer: timer,
        podcasts: FakePodcastRepository.new,
        states: () => states,
      );
      downloads = FakeDownloadManager();
      deleter = DeleteAfterListening(states: states, downloads: downloads);
      addTearDown(() async {
        await deleter.dispose();
        await advancer.dispose();
        await timer.dispose();
        await tracker.dispose();
      });
      settings.seed(
        alpha.feedUrl,
        const PodcastPlaybackSettings(skipOutroSeconds: 60),
      );
    });

    final atOutro = tenMinutes - const Duration(seconds: 60);

    test('the tracker marks it played and the queue advances', () async {
      await start(one);
      await positionAt(atOutro);
      await pumpEventQueue();
      expect(states.markPlayedCalls, [(alpha.feedUrl, 'one')]);
      expect(player.state.episode, same(two), reason: 'the queue advanced');
      expect(queue.current, isEmpty);
      await deleter.idle;
    });

    test('an end-of-episode sleep timer fires and the queue stays', () async {
      await start(one);
      timer.startAtEndOfEpisode();
      await positionAt(atOutro);
      await pumpEventQueue();
      expect(states.markPlayedCalls, [(alpha.feedUrl, 'one')]);
      expect(timer.state, isA<SleepTimerOff>());
      expect(player.state.episode, same(one));
      expect(queue.current, hasLength(1), reason: 'nothing advanced');
    });

    test('a completion reported before the audio started advances nothing and '
        'keeps the sleep timer', () async {
      audio.dataOnLoad = false;
      await start(one);
      timer.startAtEndOfEpisode();
      audio.stateCtl.add(PlayerState(true, ProcessingState.completed));
      await pumpEventQueue();
      expect(player.state.completed, isFalse);
      expect(states.markPlayedCalls, isEmpty);
      expect(timer.state, isNot(isA<SleepTimerOff>()));
      expect(player.state.episode, same(one));
      expect(queue.current, hasLength(1));
    });

    test('a saved position in the outro completes before any audio: played '
        'and the queue advances', () async {
      audio.dataOnLoad = false;
      states.seed(
        alpha.feedUrl,
        'one',
        EpisodeState(position: atOutro + const Duration(seconds: 5)),
      );
      await start(one);
      await pumpEventQueue();
      expect(states.markPlayedCalls, [(alpha.feedUrl, 'one')]);
      expect(player.state.episode, same(two), reason: 'the queue advanced');
    });

    test('delete-after-listening deletes the download', () async {
      downloads.seed(
        EpisodeDownload(
          feedUrl: alpha.feedUrl,
          guid: 'one',
          status: DownloadStatus.downloaded,
          createdAt: DateTime.utc(2026),
          attemptId: 'attempt-1',
        ),
      );
      await start(one);
      await positionAt(atOutro);
      await pumpEventQueue();
      await deleter.idle;
      expect(downloads.autoDeleteCalls, [(alpha.feedUrl, 'one')]);
    });

    test('the position is not saved again after it completed', () async {
      await start(one);
      await positionAt(const Duration(minutes: 1));
      await positionAt(atOutro);
      await pumpEventQueue();
      final saves = states.savePositionCalls.length;
      await positionAt(atOutro + const Duration(seconds: 20));
      await pumpEventQueue();
      expect(states.savePositionCalls, hasLength(saves));
    });
  });
}

class _BrokenSettings extends FakePodcastPlaybackSettingsRepository {
  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) =>
      Stream.error(StateError('db down'));
}

/// Emits its value only after [release].
class _SlowSettings extends FakePodcastPlaybackSettingsRepository {
  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) async* {
    await _gate.future;
    yield* super.watch(feedUrl);
  }
}
