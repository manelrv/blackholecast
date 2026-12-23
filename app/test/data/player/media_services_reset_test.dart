import 'dart:async';

import 'package:blackholecast/data/player/audio_session_controller.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/session_activation.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_episode_player.dart';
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
        reloadPaused: () async => log.add('reloadPaused'),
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

    test(
      'a failing reconfigure is survived and the next reset works',
      () async {
        var fail = true;
        await controller.dispose();
        controller = AudioSessionController(
          player,
          interruptions: const Stream.empty(),
          becomingNoisy: const Stream.empty(),
          mediaServicesWereReset: resets.stream,
          reconfigure: () async {
            if (fail) throw StateError('no session');
            log.add('reconfigure');
          },
          reloadPaused: () async => log.add('reloadPaused'),
        );
        await player.play(podcast, ep);
        await reset();
        expect(log, isEmpty);
        fail = false;
        await reset();
        expect(log, ['reconfigure', 'reloadPaused']);
      },
    );
  });

  group('sessionResets', () {
    test('is the platform stream on iOS and macOS', () {
      final source = const Stream<void>.empty();
      expect(sessionResets(TargetPlatform.iOS, () => source), same(source));
      expect(sessionResets(TargetPlatform.macOS, () => source), same(source));
    });

    test('is ignored on Android, Windows and Linux', () {
      for (final platform in [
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
}
