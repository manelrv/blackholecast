import 'dart:async';

import 'package:audio_service/audio_service.dart' as session;
import 'package:connectivity_plus/connectivity_plus.dart';

import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/network/connectivity_network_status.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations_en.dart';
import 'package:blackholecast/ui/player/playback_error_text.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

class _Network implements NetworkStatus {
  final changes = StreamController<NetworkType>.broadcast();
  @override
  Stream<NetworkType> watch() => changes.stream;
}

void main() {
  const stopped = Duration(minutes: 11, seconds: 45, milliseconds: 392);
  const old = Duration(minutes: 8, seconds: 13);
  const duration = Duration(hours: 1);
  const lostMessage =
      'Connection lost. Playback can resume when you’re back online.';
  final first = episode('A');
  final second = episode('B');

  void scenario(
    void Function(
      FakeAsync,
      ControlledAudio,
      JustAudioEpisodePlayer,
      _Network,
      EpisodeAudioHandler,
    )
    check, {
    bool networkError = true,
    bool offline = true,
    NetworkStatus? networkStatus,
    Future<void> Function()? flush,
    List<session.PlaybackState>? published,
  }) {
    fakeAsync((time) {
      final audio = ControlledAudio()..dataOnLoad = true;
      final network = _Network();
      final player = JustAudioEpisodePlayer(
        audio: audio,
        network: networkStatus ?? network,
      );
      final handler = EpisodeAudioHandler(player, flush: flush ?? () async {});
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      audio.setUrlCompleters.single.complete(duration);
      time.flushMicrotasks();
      audio.positionCtl.add(old);
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      expect(player.state.audioStarted, isTrue);
      expect(player.state.playing, isTrue);
      final sub = published == null
          ? null
          : handler.playbackState.skip(1).listen(published.add);
      if (offline) network.changes.add(NetworkType.none);
      audio.errorCtl.add(
        networkError
            ? PlayerException(
                0,
                'Source error',
                0,
                networkFailurePosition: stopped,
              )
            : PlayerException(0, 'Unsupported format', 0),
      );
      time.flushMicrotasks();
      // A status that answers at once already started the reload.
      if (networkError && networkStatus == null) {
        expect(player.state.playing, isFalse);
        expect(player.state.loading, isFalse);
        expect(player.state.position, stopped);
        expect(
          playbackErrorText(AppLocalizationsEn(), player.state.error!),
          lostMessage,
        );
        audio.positionCtl.add(Duration.zero);
        audio.stateCtl.add(PlayerState(true, ProcessingState.idle));
        time.flushMicrotasks();
        expect(player.state.playing, isFalse);
        expect(player.state.position, stopped);
      }
      check(time, audio, player, network, handler);
      unawaited(sub?.cancel());
      unawaited(handler.dispose());
      if (!audio.disposed) unawaited(player.dispose());
      unawaited(network.changes.close());
      time.flushMicrotasks();
    });
  }

  void expectRestart(
    FakeAsync time,
    ControlledAudio audio,
    JustAudioEpisodePlayer player,
  ) {
    expect(audio.initialPositions, [null, stopped]);
    expect(player.state.error, isNull);
    audio.setUrlCompleters.last.complete(duration);
    time.flushMicrotasks();
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    time.flushMicrotasks();
    expect(player.state.playing, isTrue);
    expect(player.state.position, stopped);
    expect(audio.playCalls, 2);
  }

  void expectWaiting(session.PlaybackState state) {
    expect(state.processingState, session.AudioProcessingState.buffering);
    expect(state.speed, 0);
    expect(state.playing, isTrue);
    expect(state.errorMessage, isNull);
    expect(state.controls, contains(session.MediaControl.pause));
    expect(state.updatePosition, stopped);
  }

  void expectPaused(session.PlaybackState state) {
    expect(state.processingState, session.AudioProcessingState.error);
    expect(state.playing, isFalse);
    expect(state.errorMessage, 'AudioConnectionLost');
    expect(state.controls, contains(session.MediaControl.play));
    expect(state.updatePosition, stopped);
  }

  test('media session reports buffering while reconnect is pending', () {
    scenario((time, audio, player, network, handler) {
      expectWaiting(handler.playbackState.value);
    });
  });

  test('media session freezes during loading and rebuffering', () {
    fakeAsync((time) {
      final audio = ControlledAudio()..dataOnLoad = true;
      final player = JustAudioEpisodePlayer(audio: audio);
      final handler = EpisodeAudioHandler(player, flush: () async {});
      unawaited(player.setSpeed(1.5));
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      audio.setUrlCompleters.single.complete(duration);
      time.flushMicrotasks();

      final published = <session.PlaybackState>[];
      final sub = handler.playbackState.skip(1).listen(published.add);
      for (final phase in [
        ProcessingState.loading,
        ProcessingState.buffering,
      ]) {
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 3));
        expect(
          published.last.processingState,
          session.AudioProcessingState.ready,
        );
        expect(published.last.speed, 1.5);
        expect(published.last.playing, isTrue);

        audio.stateCtl.add(PlayerState(true, phase));
        time.flushMicrotasks();
        expect(
          published.last.processingState,
          session.AudioProcessingState.loading,
        );
        expect(published.last.speed, 0);
        expect(published.last.playing, isTrue);
        expect(published.last.errorMessage, isNull);

        final count = published.length;
        time.elapse(const Duration(seconds: 3));
        audio.positionCtl.add(player.state.position);
        time.flushMicrotasks();
        expect(published, hasLength(count));
      }
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 3));
      expect(
        published.last.processingState,
        session.AudioProcessingState.ready,
      );
      expect(published.last.speed, 1.5);
      expect(published.last.playing, isTrue);
      unawaited(sub.cancel());
      unawaited(handler.dispose());
      unawaited(player.dispose());
      time.flushMicrotasks();
    });
  });

  test('media session stays at speed 0 through iOS loading pulses', () {
    fakeAsync((time) {
      final audio = ControlledAudio()..dataOnLoad = true;
      final network = _Network();
      final player = JustAudioEpisodePlayer(audio: audio, network: network);
      network.changes.add(NetworkType.none);
      final handler = EpisodeAudioHandler(player, flush: () async {});
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      audio.setUrlCompleters.single.complete(duration);
      time.flushMicrotasks();
      const start = Duration(minutes: 5);
      audio.positionCtl.add(start);
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();

      final published = <session.PlaybackState>[];
      final sub = handler.playbackState.skip(1).listen(published.add);
      audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      for (var i = 0; i < 17; i++) {
        time.elapse(const Duration(milliseconds: 570));
        audio.positionCtl.add(start + Duration(milliseconds: 400 * (i + 1)));
        audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        time.flushMicrotasks();
      }
      expect(published, isNotEmpty);
      expect(published.map((s) => s.speed).toSet(), {0});
      expect(published.every((s) => s.playing), isTrue);
      // The engine crept 6.8 s without audio: nothing shows it.
      expect(published.map((s) => s.updatePosition).toSet(), {start});
      expect(player.state.position, start);
      expect(audio.seekCalls, isEmpty);

      time.elapse(const Duration(milliseconds: 2900));
      expect(published.last.speed, 0);
      expect(audio.seekCalls, isEmpty);
      time.elapse(const Duration(milliseconds: 200));
      expect(published.last.speed, 1.0);
      expect(published.last.playing, isTrue);
      // Back to where the audio stopped, once.
      expect(audio.seekCalls, [start]);
      expect(player.state.position, start);
      time.elapse(const Duration(seconds: 10));
      expect(audio.seekCalls, [start]);
      unawaited(sub.cancel());
      unawaited(handler.dispose());
      unawaited(player.dispose());
      time.flushMicrotasks();
    });
  });

  // Offline iOS trace: loading pulses while the engine's clock creeps.
  void creptStall(
    void Function(
      FakeAsync time,
      ControlledAudio audio,
      JustAudioEpisodePlayer player,
      _Network network,
      Duration start,
    )
    check,
  ) {
    fakeAsync((time) {
      final audio = ControlledAudio()..dataOnLoad = true;
      final network = _Network();
      final player = JustAudioEpisodePlayer(audio: audio, network: network);
      network.changes.add(NetworkType.none);
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      audio.setUrlCompleters.single.complete(duration);
      time.flushMicrotasks();
      const start = Duration(minutes: 5);
      audio.positionCtl.add(start);
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      for (var i = 0; i < 10; i++) {
        audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        audio.positionCtl.add(start + Duration(milliseconds: 400 * (i + 1)));
        time.elapse(const Duration(milliseconds: 570));
      }
      expect(player.state.stalled, isTrue);
      expect(player.state.position, start);
      expect(audio.seekCalls, isEmpty);
      check(time, audio, player, network, start);
      unawaited(player.dispose());
      unawaited(network.changes.close());
      time.flushMicrotasks();
    });
  }

  test('the network returning rewinds a crept stall at once, once', () {
    creptStall((time, audio, player, network, start) {
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.seekCalls, [start]);
      expect(player.state.position, start);
      time.elapse(const Duration(seconds: 10));
      expect(player.state.stalled, isFalse);
      expect(audio.seekCalls, [start]);
    });
  });

  test('pausing a crept stall leaves the player at the stall start', () {
    creptStall((time, audio, player, network, start) {
      final published = <session.PlaybackState>[];
      final handler = EpisodeAudioHandler(player, flush: () async {});
      final sub = handler.playbackState.skip(1).listen(published.add);
      unawaited(player.pause());
      time.flushMicrotasks();
      audio.stateCtl.add(PlayerState(false, ProcessingState.ready));
      audio.positionCtl.add(start);
      time.flushMicrotasks();
      expect(audio.seekCalls, [start]);
      expect(player.state.playing, isFalse);
      expect(player.state.position, start);
      expect(published.last.playing, isFalse);
      expect(published.last.updatePosition, start);

      unawaited(player.resume());
      time.flushMicrotasks();
      expect(audio.playCalls, 2);
      expect(player.state.position, start);
      expect(audio.seekCalls, [start]);
      unawaited(sub.cancel());
      unawaited(handler.dispose());
    });
  });

  test('a short rebuffer neither freezes nor rewinds the position', () {
    fakeAsync((time) {
      final audio = ControlledAudio()..dataOnLoad = true;
      final player = JustAudioEpisodePlayer(audio: audio);
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      audio.setUrlCompleters.single.complete(duration);
      time.flushMicrotasks();
      audio.positionCtl.add(const Duration(minutes: 5));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();

      audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
      time.flushMicrotasks();
      expect(player.state.stalled, isTrue);
      audio.positionCtl.add(const Duration(minutes: 5, milliseconds: 300));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 3));
      audio.positionCtl.add(const Duration(minutes: 5, seconds: 3));
      time.flushMicrotasks();

      expect(player.state.stalled, isFalse);
      expect(player.state.position, const Duration(minutes: 5, seconds: 3));
      expect(audio.seekCalls, isEmpty);
      unawaited(player.dispose());
      time.flushMicrotasks();
    });
  });

  test('network failure shows Play and manual retry starts exactly there', () {
    scenario((time, audio, player, network, handler) {
      unawaited(player.resume());
      time.flushMicrotasks();
      expectRestart(time, audio, player);
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
    });
  });

  test('every media session state stays playing through auto-resume', () {
    final published = <session.PlaybackState>[];
    scenario((time, audio, player, network, handler) {
      time.elapse(const Duration(minutes: 9, seconds: 59));
      expect(audio.setUrlCalls, hasLength(1));
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      // The stopped engine prepares the new source before play is called.
      audio.stateCtl.add(PlayerState(false, ProcessingState.loading));
      audio.stateCtl.add(PlayerState(false, ProcessingState.ready));
      time.flushMicrotasks();
      expectRestart(time, audio, player);
      expectWaiting(published.first);
      final resumed = published.removeLast();
      expect(resumed.processingState, session.AudioProcessingState.ready);
      expect(resumed.playing, isTrue);
      expect(resumed.errorMessage, isNull);
      expect(resumed.updatePosition, stopped);
      expect(published.map((s) => s.playing), everyElement(isTrue));
      expect(published.map((s) => s.errorMessage), everyElement(isNull));
      expect(
        published.map((s) => s.processingState),
        everyElement(
          isIn([
            session.AudioProcessingState.buffering,
            session.AudioProcessingState.loading,
          ]),
        ),
      );
    }, published: published);
  });

  final flap = PlayerException(
    0,
    'Source error',
    0,
    networkFailurePosition: Duration.zero,
  );

  test('failed auto-resume waits again within the original window', () {
    scenario((time, audio, player, network, handler) {
      time.elapse(const Duration(minutes: 9));
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      network.changes.add(NetworkType.none);
      audio.setUrlCompleters.last.completeError(flap);
      time.flushMicrotasks();
      expectWaiting(handler.playbackState.value);
      expect(player.state.playing, isFalse);
      expect(player.state.position, stopped);
      network.changes.add(NetworkType.mobile);
      time.flushMicrotasks();
      expect(audio.initialPositions, [null, stopped, stopped]);
      audio.setUrlCompleters.last.completeError(flap);
      time.flushMicrotasks();
      expectWaiting(handler.playbackState.value);
      time.elapse(const Duration(minutes: 1));
      expectPaused(handler.playbackState.value);
      expect(audio.playCalls, 1);
    });
  });

  test('the original deadline cancels an in-flight auto-resume', () {
    scenario((time, audio, player, network, handler) {
      time.elapse(const Duration(minutes: 9, seconds: 59));
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.initialPositions, [null, stopped]);
      time.elapse(const Duration(seconds: 1));
      audio.setUrlCompleters.last.completeError(flap);
      time.flushMicrotasks();
      expectPaused(handler.playbackState.value);
      expect(audio.playCalls, 1);
      expect(audio.setUrlCalls, hasLength(2));
    });
  });

  test('notification pause cancels an in-flight auto-resume', () {
    scenario((time, audio, player, network, handler) {
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      unawaited(handler.pause());
      time.flushMicrotasks();
      audio.setUrlCompleters.last.complete(duration);
      time.flushMicrotasks();
      expectPaused(handler.playbackState.value);
      expect(audio.playCalls, 1);
      expect(audio.setUrlCalls, hasLength(2));
    });
  });

  test('media session goes from buffering to paused at ten minutes', () {
    scenario((time, audio, player, network, handler) {
      time.elapse(const Duration(minutes: 9, seconds: 59, milliseconds: 999));
      final waiting = handler.playbackState.value;
      time.elapse(const Duration(milliseconds: 1));
      expectPaused(handler.playbackState.value);
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
      expect(player.state.playing, isFalse);
      expect(player.state.position, stopped);
      expect(
        playbackErrorText(AppLocalizationsEn(), player.state.error!),
        lostMessage,
      );
      expectWaiting(waiting);
    });
  });

  test('media session pause cancels reconnect and keeps the position', () {
    scenario((time, audio, player, network, handler) {
      final waiting = handler.playbackState.value;
      unawaited(handler.pause());
      time.flushMicrotasks();
      expectPaused(handler.playbackState.value);
      network.changes.add(NetworkType.mobile);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
      expect(player.state.playing, isFalse);
      expect(player.state.position, stopped);
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      expectRestart(time, audio, player);
      expectWaiting(waiting);
    });
  });

  test('media session stop cancels automatic resume', () {
    var flushes = 0;
    scenario((time, audio, player, network, handler) {
      unawaited(handler.stop());
      time.flushMicrotasks();
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(flushes, 1);
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
      expect(player.state.playing, isFalse);
      expect(player.state.position, stopped);
      expectPaused(handler.playbackState.value);
    }, flush: () async => flushes++);
  });

  test('disposing the player ends media session buffering', () {
    scenario((time, audio, player, network, handler) {
      expectWaiting(handler.playbackState.value);
      unawaited(player.dispose());
      time.flushMicrotasks();
      expectPaused(handler.playbackState.value);
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
    });
  });

  test('another episode cancels automatic resume', () {
    scenario((time, audio, player, network, handler) {
      unawaited(player.play(podcast, second));
      time.flushMicrotasks();
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, [
        first.enclosure.url.toString(),
        second.enclosure.url.toString(),
      ]);
      expect(audio.initialPositions, [null, null]);
      expect(player.state.episode, second);
      expect(player.state.error, isNull);
      final loading = handler.playbackState.value;
      expect(loading.processingState, session.AudioProcessingState.loading);
      expect(loading.playing, isTrue);
      expect(loading.errorMessage, isNull);
    });
  });

  // I1: the stream dies while the device still reports a network (a socket
  // the Wi-Fi power save dropped): no network change ever comes, so the
  // player tries again on its own.
  test('a network failure while online retries after a growing wait', () {
    scenario((time, audio, player, network, handler) {
      expect(audio.setUrlCalls, hasLength(1));
      // 1, 2, 4, 8, 15, 30 s, then every 30 s; each wait counts from the
      // failure of the previous reload (immediate here).
      for (final seconds in [1, 2, 4, 8, 15, 30, 30]) {
        final count = audio.setUrlCalls.length;
        time.elapse(
          Duration(seconds: seconds) - const Duration(milliseconds: 1),
        );
        expect(audio.setUrlCalls, hasLength(count));
        time.elapse(const Duration(milliseconds: 1));
        expect(audio.setUrlCalls, hasLength(count + 1));
        expect(audio.initialPositions.last, stopped);
        expectWaiting(handler.playbackState.value);
        audio.setUrlCompleters.last.completeError(flap);
        time.flushMicrotasks();
        expectWaiting(handler.playbackState.value);
        expect(player.state.position, stopped);
      }
    }, offline: false);
  });

  test('a recovered reload stops the retries', () {
    scenario((time, audio, player, network, handler) {
      time.elapse(const Duration(seconds: 1));
      audio.setUrlCompleters.last.completeError(flap);
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 2));
      expect(audio.setUrlCalls, hasLength(3));
      audio.setUrlCompleters.last.complete(duration);
      time.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      expect(player.state.playing, isTrue);
      expect(player.state.error, isNull);
      expect(player.state.position, stopped);
      expect(player.state.waitingForNetwork, isFalse);
      time.elapse(const Duration(minutes: 11));
      expect(audio.setUrlCalls, hasLength(3));
    }, offline: false);
  });

  test('online retries hit each boundary but never the deadline', () {
    scenario((time, audio, player, network, handler) {
      final attempts = [1, 3, 7, 15, 30, for (var s = 60; s < 600; s += 30) s];
      var previous = 0;
      for (final second in attempts) {
        final count = audio.setUrlCalls.length;
        time.elapse(Duration(milliseconds: (second - previous) * 1000 - 1));
        expect(audio.setUrlCalls, hasLength(count));
        time.elapse(const Duration(milliseconds: 1));
        expect(audio.setUrlCalls, hasLength(count + 1));
        expect(audio.initialPositions.last, stopped);
        audio.setUrlCompleters.last.completeError(flap);
        time.flushMicrotasks();
        previous = second;
      }
      time.elapse(const Duration(milliseconds: 29999));
      expectWaiting(handler.playbackState.value);
      time.elapse(const Duration(milliseconds: 1));
      expectPaused(handler.playbackState.value);
      expect(audio.setUrlCalls, hasLength(1 + attempts.length));
      time.elapse(const Duration(minutes: 5));
      expect(audio.setUrlCalls, hasLength(1 + attempts.length));
    }, offline: false);
  });

  // The production status emits the current state on subscribe: online, the
  // first reload is immediate and the 1 s wait starts after it fails.
  test('the immediate reload does not use up the first wait', () {
    final status = ConnectivityNetworkStatus.withSource(
      check: () async => [ConnectivityResult.wifi],
      changes: const Stream<List<ConnectivityResult>>.empty(),
    );
    scenario(
      (time, audio, player, network, handler) {
        expect(audio.setUrlCalls, hasLength(2));
        expect(audio.initialPositions, [null, stopped]);
        audio.setUrlCompleters.last.completeError(flap);
        time.flushMicrotasks();
        time.elapse(const Duration(milliseconds: 999));
        expect(audio.setUrlCalls, hasLength(2));
        time.elapse(const Duration(milliseconds: 1));
        expect(audio.setUrlCalls, hasLength(3));
      },
      offline: false,
      networkStatus: status,
    );
  });

  test('a permanent reload failure ends automatic reconnect', () {
    scenario((time, audio, player, network, handler) {
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      audio.setUrlCompleters.last.completeError(
        PlayerException(0, 'Unsupported format', 0),
      );
      time.flushMicrotasks();
      expect(player.state.error, 'Unsupported format');
      expect(player.state.waitingForNetwork, isFalse);
      expect(player.state.playing, isFalse);
      time.elapse(const Duration(minutes: 10));
      network.changes.add(NetworkType.mobile);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      expect(player.state.error, 'Unsupported format');
    });
  });

  test('retries while online keep the last wait and end at ten minutes', () {
    scenario((time, audio, player, network, handler) {
      var answered = 1;
      void failNew() {
        while (answered < audio.setUrlCompleters.length) {
          audio.setUrlCompleters[answered++].completeError(flap);
        }
        time.flushMicrotasks();
      }

      // 1 + 2 + 4 + 8 + 15 + 30 s, then every 30 s.
      for (var i = 0; i < 63; i++) {
        time.elapse(const Duration(seconds: 1));
        failNew();
      }
      expect(audio.setUrlCalls, hasLength(7));
      time.elapse(const Duration(seconds: 30));
      failNew();
      expect(audio.setUrlCalls, hasLength(8));
      for (var i = 0; i < 600; i++) {
        time.elapse(const Duration(seconds: 1));
        failNew();
      }
      final calls = audio.setUrlCalls.length;
      expectPaused(handler.playbackState.value);
      expect(player.state.waitingForNetwork, isFalse);
      time.elapse(const Duration(minutes: 5));
      failNew();
      expect(audio.setUrlCalls, hasLength(calls));
      expect(audio.playCalls, 1);
    }, offline: false);
  });

  test('offline waits for the network instead of retrying', () {
    scenario((time, audio, player, network, handler) {
      time.elapse(const Duration(minutes: 5));
      expect(audio.setUrlCalls, hasLength(1));
      expectWaiting(handler.playbackState.value);
    });
  });

  test('pause while online stops the retries', () {
    scenario((time, audio, player, network, handler) {
      unawaited(handler.pause());
      time.flushMicrotasks();
      expectPaused(handler.playbackState.value);
      time.elapse(const Duration(minutes: 11));
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
    }, offline: false);
  });

  test('a non-network source error stays generic and does not auto-resume', () {
    scenario((time, audio, player, network, handler) {
      expect(player.state.error, 'Unsupported format');
      final failed = handler.playbackState.value;
      expect(failed.processingState, session.AudioProcessingState.error);
      expect(failed.playing, isFalse);
      expect(failed.errorMessage, 'Unsupported format');
      expect(player.state.playing, isFalse);
      expect(player.state.position, old);
      expect(
        playbackErrorText(AppLocalizationsEn(), player.state.error!),
        AppLocalizationsEn().playerError,
      );
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
    }, networkError: false);
  });
}
