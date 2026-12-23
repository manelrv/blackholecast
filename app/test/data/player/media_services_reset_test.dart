import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:blackholecast/data/network/connectivity_network_status.dart';
import 'package:blackholecast/data/player/audio_session_controller.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/session_activation.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

/// I30 iPhone: after iOS resets the media services the session is configured
/// and activated again and what was loaded is rebuilt, paused.
void main() {
  group('AudioSessionController', () {
    late FakeEpisodePlayer player;
    late StreamController<void> resets;
    late List<String> log;
    late AudioSessionController controller;
    final ep = episode('A');

    setUp(() {
      player = FakeEpisodePlayer();
      resets = StreamController<void>.broadcast();
      log = [];
      controller = AudioSessionController(
        player,
        interruptions: const Stream.empty(),
        becomingNoisy: const Stream.empty(),
        mediaServicesWereReset: resets.stream,
        reconfigure: () async => log.add('reconfigure'),
        reloadPaused: (after) async {
          await after;
          log.add('reloadPaused');
        },
      );
    });
    tearDown(() async {
      await controller.dispose();
      await resets.close();
    });

    Future<void> reset() async {
      resets.add(null);
      await pumpEventQueue();
    }

    test('an episode is reloaded paused, after the session is back', () async {
      await player.play(podcast, ep);
      await reset();
      expect(log, ['reconfigure', 'reloadPaused']);
      expect(player.resumeCalls, 0);
    });

    test('a station is stopped (it shows Play), not reloaded', () async {
      await player.playStation(
        const RadioStation(
          id: 'r',
          name: 'R',
          streamUrl: 'https://live.test/r',
        ),
      );
      await reset();
      expect(log, ['reconfigure']);
      expect(player.pauseCalls, 1);
      expect(player.state.playing, isFalse);
      expect(player.state.station, isNotNull);
    });

    test('with nothing loaded only the session is set up again', () async {
      await reset();
      expect(log, ['reconfigure']);
      expect(player.pauseCalls, 0);
    });

    test('a failing reconfigure still ends the episode paused', () async {
      await controller.dispose();
      controller = AudioSessionController(
        player,
        interruptions: const Stream.empty(),
        becomingNoisy: const Stream.empty(),
        mediaServicesWereReset: resets.stream,
        reconfigure: () async => throw StateError('no session'),
        reloadPaused: (after) async {
          await after;
          log.add('reloadPaused');
        },
      );
      await player.play(podcast, ep);
      await reset();
      expect(log, ['reloadPaused']);
    });

    test('a failing reconfigure still pauses a station', () async {
      await controller.dispose();
      controller = AudioSessionController(
        player,
        interruptions: const Stream.empty(),
        becomingNoisy: const Stream.empty(),
        mediaServicesWereReset: resets.stream,
        reconfigure: () async => throw StateError('no session'),
        reloadPaused: (after) async {
          await after;
          log.add('reloadPaused');
        },
      );
      await player.playStation(
        const RadioStation(
          id: 'r',
          name: 'R',
          streamUrl: 'https://live.test/r',
        ),
      );
      await reset();
      expect(player.state.playing, isFalse);
      expect(log, isEmpty);
    });

    test('a failing reload does not stop the next reset', () async {
      var fail = true;
      await controller.dispose();
      controller = AudioSessionController(
        player,
        interruptions: const Stream.empty(),
        becomingNoisy: const Stream.empty(),
        mediaServicesWereReset: resets.stream,
        reconfigure: () async => log.add('reconfigure'),
        reloadPaused: (after) async {
          await after;
          if (fail) throw StateError('boom');
          log.add('reloadPaused');
        },
      );
      await player.play(podcast, ep);
      await reset();
      fail = false;
      await reset();
      expect(log, ['reconfigure', 'reconfigure', 'reloadPaused']);
    });

    test(
      'the reset forgets an interruption resume, also while it runs',
      () async {
        final slow = Completer<void>();
        final interruptions = StreamController<AudioInterruptionEvent>();
        addTearDown(interruptions.close);
        await controller.dispose();
        controller = AudioSessionController(
          player,
          interruptions: interruptions.stream,
          becomingNoisy: const Stream.empty(),
          mediaServicesWereReset: resets.stream,
          reconfigure: () => slow.future,
          reloadPaused: (after) async {},
        );
        await player.play(podcast, ep);
        interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        expect(player.pauseCalls, 1);
        await reset();
        interruptions.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        slow.complete();
        await pumpEventQueue();
        expect(player.resumeCalls, 0);
      },
    );
  });

  group('sessionResets', () {
    test('is the platform stream on iOS', () {
      final source = const Stream<void>.empty();
      expect(sessionResets(TargetPlatform.iOS, () => source), same(source));
    });

    test('is ignored elsewhere (AVAudioSession is iOS only)', () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.android,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(sessionResets(platform, () => fail('must not be read')), isNull);
      }
    });
  });

  group('JustAudioEpisodePlayer.reloadPaused', () {
    late ControlledAudio audio;
    late JustAudioEpisodePlayer player;
    final ep = episode('A');
    late ControlledAudio outroAudio;

    setUp(() async {
      audio = ControlledAudio()..dataOnLoad = true;
      player = JustAudioEpisodePlayer(audio: audio);
      addTearDown(player.dispose);
      final loading = player.play(podcast, ep);
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 10));
      await loading;
      await pumpEventQueue();
      audio.positionCtl.add(const Duration(seconds: 42));
      await pumpEventQueue();
    });

    test('loads the episode again at its position and does not play', () async {
      final loadId = player.state.loadId;
      final plays = audio.playCalls;
      final reloading = player.reloadPaused();
      await pumpEventQueue();
      expect(audio.setUrlCalls, hasLength(2));
      expect(audio.initialPositions.last, const Duration(seconds: 42));
      audio.setUrlCompleters.last.complete(const Duration(minutes: 10));
      await reloading;
      audio.stateCtl.add(PlayerState(false, ProcessingState.ready));
      await pumpEventQueue();
      expect(audio.playCalls, plays);
      expect(player.state.playing, isFalse);
      expect(player.state.loading, isFalse);
      expect(player.state.episode, ep);
      expect(player.state.loadId, loadId);
      expect(player.state.error, isNull);
    });

    test('Play afterwards plays the reloaded episode', () async {
      final reloading = player.reloadPaused();
      await pumpEventQueue();
      audio.setUrlCompleters.last.complete(const Duration(minutes: 10));
      await reloading;
      final plays = audio.playCalls;
      await player.resume();
      await pumpEventQueue();
      expect(audio.playCalls, plays + 1);
    });

    Future<JustAudioEpisodePlayer> reloadedInOutro() async {
      // The duration is unknown while the episode plays; the reload learns it.
      final settings = FakePodcastPlaybackSettingsRepository()
        ..seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(skipOutroSeconds: 60),
        );
      final a = ControlledAudio()..dataOnLoad = true;
      outroAudio = a;
      final p = JustAudioEpisodePlayer(audio: a, podcastSettings: settings);
      addTearDown(p.dispose);
      final loading = p.play(podcast, episode('B'));
      await pumpEventQueue();
      a.setUrlCompleters.single.complete(null);
      await loading;
      a.stateCtl.add(PlayerState(true, ProcessingState.ready));
      a.positionCtl.add(const Duration(seconds: 580));
      await pumpEventQueue();
      expect(p.state.completed, isFalse);

      final reloading = p.reloadPaused();
      await pumpEventQueue();
      a.setUrlCompleters.last.complete(const Duration(seconds: 600));
      await reloading;
      a.stateCtl.add(PlayerState(false, ProcessingState.ready));
      a.positionCtl.add(const Duration(seconds: 580));
      await pumpEventQueue();
      expect(p.state.completed, isFalse, reason: 'outro suppressed');
      expect(p.state.playing, isFalse);
      expect(p.state.position, const Duration(seconds: 580));
      expect(a.playCalls, 1, reason: 'only the explicit first play');
      return p;
    }

    test(
      'a paused reload inside the outro zone suppresses the outro',
      () async {
        await reloadedInOutro();
      },
    );

    test('the outro applies again once it plays', () async {
      final p = await reloadedInOutro();
      await p.resume();
      outroAudio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      outroAudio.positionCtl.add(const Duration(seconds: 581));
      await pumpEventQueue();
      expect(p.state.completed, isTrue);
    });

    test('the outro applies again once the user seeks', () async {
      final p = await reloadedInOutro();
      await p.seek(const Duration(seconds: 585));
      await pumpEventQueue();
      expect(p.state.completed, isTrue);
    });

    test('ignores a late completion while reconfigure is held', () async {
      final held = Completer<void>();
      final reloading = player.reloadPaused(held.future);
      await pumpEventQueue();
      // The discarded source reports its end while the session is set up.
      audio.stateCtl.add(PlayerState(true, ProcessingState.completed));
      await pumpEventQueue();
      expect(player.state.completed, isFalse);
      held.complete();
      await pumpEventQueue();
      audio.setUrlCompleters.last.complete(const Duration(minutes: 10));
      await reloading;
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isFalse);
    });

    test('dispose releases a reload waiting for reconfigure', () async {
      final held = Completer<void>();
      final reloading = player.reloadPaused(held.future);
      await pumpEventQueue();
      final loads = audio.setUrlCalls.length;
      await player.dispose();
      await reloading.timeout(const Duration(seconds: 1));
      // A late failure of what it waited for is observed, not unhandled.
      held.completeError(StateError('late'));
      await pumpEventQueue();
      expect(audio.setUrlCalls, hasLength(loads));
    });

    test('does nothing for a station', () async {
      final station = const RadioStation(
        id: 'r',
        name: 'R',
        streamUrl: 'https://live.test/r',
      );
      unawaited(player.playStation(station));
      await pumpEventQueue();
      final loads = audio.setUrlCalls.length;
      await player.reloadPaused();
      expect(audio.setUrlCalls, hasLength(loads));
    });
  });

  // A reset ends the reconnect of a lost connection: nothing plays later when
  // the network is back, and the reset itself reports no new error.
  for (final online in [false, true]) {
    test('a reset ends the reconnect of a lost connection (online: $online)', () {
      fakeAsync((time) {
        const lostAt = Duration(minutes: 11);
        const duration = Duration(hours: 1);
        final audio = ControlledAudio()..dataOnLoad = true;
        final network = StreamController<List<ConnectivityResult>>.broadcast();
        final player = JustAudioEpisodePlayer(
          audio: audio,
          network: ConnectivityNetworkStatus.withSource(
            check: () async => [
              online ? ConnectivityResult.wifi : ConnectivityResult.none,
            ],
            changes: network.stream,
          ),
        );
        final resets = StreamController<void>();
        final controller = AudioSessionController(
          player,
          interruptions: const Stream.empty(),
          becomingNoisy: const Stream.empty(),
          mediaServicesWereReset: resets.stream,
          reconfigure: () async {},
          reloadPaused: player.reloadPaused,
        );
        final seen = <PlaybackState>[];
        try {
          unawaited(player.play(podcast, episode('reconnecting')));
          time.flushMicrotasks();
          audio.setUrlCompleters.single.complete(duration);
          time.flushMicrotasks();
          audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
          time.flushMicrotasks();
          expect(player.state.audioStarted, isTrue);
          audio.errorCtl.add(
            PlayerException(
              0,
              'Connection timed out',
              0,
              networkFailurePosition: lostAt,
            ),
          );
          time.flushMicrotasks();
          expect(player.state.waitingForNetwork, isTrue);
          expect(audio.setUrlCalls.length, online ? 2 : 1);

          final sub = player.states.listen(seen.add);
          resets.add(null);
          time.flushMicrotasks();
          final waitingAfterReset = player.state.waitingForNetwork;
          // The pending load of an online retry, then the network coming back.
          for (final c in audio.setUrlCompleters.skip(online ? 2 : 1)) {
            c.complete(duration);
          }
          network.add([ConnectivityResult.mobile]);
          time.flushMicrotasks();
          for (final c in audio.setUrlCompleters.skip(online ? 2 : 1)) {
            if (!c.isCompleted) c.complete(duration);
          }
          time.flushMicrotasks();
          time.elapse(const Duration(minutes: 11));
          expect(waitingAfterReset, isFalse);
          expect(player.state.position, lostAt);
          expect(player.state.playing, isFalse);
          expect(player.state.error, isNull);
          expect(
            seen.where((s) => s.error is AudioConnectionLost),
            isEmpty,
            reason: 'the reset itself reports no new connection loss',
          );
          expect(audio.playCalls, 1, reason: 'only the explicit first play');
          unawaited(sub.cancel());
        } finally {
          unawaited(controller.dispose());
          unawaited(player.dispose());
          unawaited(resets.close());
          unawaited(network.close());
          time.flushMicrotasks();
        }
      });
    });
  }

  // The reset ends what is pending at once: the network coming back or a retry
  // completing while the session is being set up again loads and plays nothing.
  for (final online in [false, true]) {
    test('nothing loads or plays while the session is set up again '
        '(online: $online)', () {
      fakeAsync((time) {
        const lostAt = Duration(minutes: 11);
        const duration = Duration(hours: 1);
        final audio = ControlledAudio()..dataOnLoad = true;
        final network = StreamController<List<ConnectivityResult>>.broadcast();
        final player = JustAudioEpisodePlayer(
          audio: audio,
          network: ConnectivityNetworkStatus.withSource(
            check: () async => [
              online ? ConnectivityResult.wifi : ConnectivityResult.none,
            ],
            changes: network.stream,
          ),
        );
        final resets = StreamController<void>();
        final reconfigure = Completer<void>();
        final controller = AudioSessionController(
          player,
          interruptions: const Stream.empty(),
          becomingNoisy: const Stream.empty(),
          mediaServicesWereReset: resets.stream,
          reconfigure: () => reconfigure.future,
          reloadPaused: player.reloadPaused,
        );
        try {
          unawaited(player.play(podcast, episode('held')));
          time.flushMicrotasks();
          audio.setUrlCompleters.single.complete(duration);
          time.flushMicrotasks();
          audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
          time.flushMicrotasks();
          audio.errorCtl.add(
            PlayerException(
              0,
              'Connection timed out',
              0,
              networkFailurePosition: lostAt,
            ),
          );
          time.flushMicrotasks();
          expect(player.state.waitingForNetwork, isTrue);
          final loads = audio.setUrlCalls.length;

          resets.add(null);
          time.flushMicrotasks();
          // Reconfigure is still pending: the network returns, retries are due
          // and the retry in flight (if any) completes.
          network.add([ConnectivityResult.mobile]);
          time.flushMicrotasks();
          for (final c in audio.setUrlCompleters.skip(1)) {
            if (!c.isCompleted) c.complete(duration);
          }
          time.flushMicrotasks();
          time.elapse(const Duration(minutes: 1));
          expect(audio.setUrlCalls.length, loads);
          expect(audio.playCalls, 1);

          reconfigure.complete();
          time.flushMicrotasks();
          for (final c in audio.setUrlCompleters.skip(loads)) {
            if (!c.isCompleted) c.complete(duration);
          }
          time.flushMicrotasks();
          time.elapse(const Duration(minutes: 11));
          expect(audio.setUrlCalls.length, loads + 1, reason: 'the rebuild');
          expect(audio.initialPositions.last, lostAt);
          expect(player.state.position, lostAt);
          expect(player.state.error, isNull);
          expect(player.state.playing, isFalse);
          expect(audio.playCalls, 1);
        } finally {
          unawaited(controller.dispose());
          unawaited(player.dispose());
          unawaited(resets.close());
          unawaited(network.close());
          time.flushMicrotasks();
        }
      });
    });
  }
}
