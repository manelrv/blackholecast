import 'dart:async';

import 'package:blackholecast/data/network/connectivity_network_status.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

const _duration = Duration(hours: 1);
const _stopped = Duration(minutes: 11);
final _transport = PlayerException(
  0,
  'Connection timed out',
  0,
  networkFailurePosition: _stopped,
);

class _Case {
  _Case(this.time) {
    player = JustAudioEpisodePlayer(
      audio: audio,
      network: ConnectivityNetworkStatus.withSource(
        check: () async => [ConnectivityResult.wifi],
        changes: changes.stream,
      ),
    );
    unawaited(player.play(podcast, episode('T15')));
    time.flushMicrotasks();
  }

  final FakeAsync time;
  final audio = ControlledAudio()..dataOnLoad = true;
  final changes = StreamController<List<ConnectivityResult>>.broadcast();
  late final JustAudioEpisodePlayer player;

  void start() {
    audio.setUrlCompleters.single.complete(_duration);
    time.flushMicrotasks();
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    time.flushMicrotasks();
    expect(player.state.audioStarted, isTrue);
    expect(player.state.playing, isTrue);
    audio.dataOnLoad = false;
  }

  void drop() {
    audio.errorCtl.add(_transport);
    time.flushMicrotasks();
    expect(player.state.waitingForNetwork, isTrue);
  }

  void dispose() {
    unawaited(player.dispose());
    time.flushMicrotasks();
    unawaited(changes.close());
    time.flushMicrotasks();
  }
}

void main() {
  test('a busy retry timer and online events neither count nor overlap', () {
    fakeAsync((time) {
      final c = _Case(time)
        ..start()
        ..drop();
      expect(c.audio.initialPositions, [null, _stopped]);
      c.changes.add([ConnectivityResult.mobile]);
      time.elapse(const Duration(seconds: 2));
      expect(c.audio.setUrlCalls, hasLength(2));
      c.audio.setUrlCompleters.last.completeError(_transport);
      time.flushMicrotasks();
      time.elapse(const Duration(milliseconds: 999));
      expect(c.audio.setUrlCalls, hasLength(2));
      time.elapse(const Duration(milliseconds: 1));
      expect(c.audio.initialPositions, [null, _stopped, _stopped]);
      c.audio.setUrlCompleters.last.completeError(
        PlayerException(0, 'Unsupported format', 0),
      );
      time.flushMicrotasks();
      expect(c.player.state.error, 'Unsupported format');
      expect(c.player.state.waitingForNetwork, isFalse);
      c.changes.add([ConnectivityResult.wifi]);
      time.elapse(const Duration(minutes: 10));
      expect(c.audio.setUrlCalls, hasLength(3));
      expect(c.player.state.error, 'Unsupported format');
      c.dispose();
    });
  });

  test('the start watchdog stops a stale reload and schedules another', () {
    fakeAsync((time) {
      final c = _Case(time)
        ..start()
        ..drop();
      final abandoned = c.audio.setUrlCompleters.last;
      expect(c.audio.stopCalls, 1);
      time.elapse(const Duration(milliseconds: 29999));
      expect(c.audio.stopCalls, 1);
      time.elapse(const Duration(milliseconds: 1));
      expect(c.audio.stopCalls, 2);
      expect(c.player.state.error, isA<AudioConnectionLost>());
      expect(c.player.state.waitingForNetwork, isTrue);
      time.elapse(const Duration(milliseconds: 999));
      expect(c.audio.setUrlCalls, hasLength(2));
      time.elapse(const Duration(milliseconds: 1));
      expect(c.audio.initialPositions, [null, _stopped, _stopped]);
      abandoned.complete(_duration);
      time.flushMicrotasks();
      expect(c.audio.playCalls, 1);
      c.dispose();
    });
  });

  test('a connection error before first playback keeps its ordinary error', () {
    fakeAsync((time) {
      final c = _Case(time);
      c.audio.setUrlCompleters.single.completeError(_transport);
      time.flushMicrotasks();
      expect(c.player.state.error, 'Connection timed out');
      expect(c.player.state.playing, isFalse);
      expect(c.player.state.loading, isFalse);
      expect(c.player.state.waitingForNetwork, isFalse);
      c.changes.add([ConnectivityResult.mobile]);
      time.elapse(const Duration(minutes: 11));
      expect(c.audio.setUrlCalls, hasLength(1));
      c.dispose();
    });
  });

  test(
    'a permanent error before the reload reaches the engine abandons it',
    () {
      fakeAsync((time) {
        final c = _Case(time)..start();
        c.audio.holdSpeeds = true;
        unawaited(c.player.setSpeed(1.25));
        time.flushMicrotasks();
        final pendingSpeed = c.audio.speedGates.single;
        c.drop();
        expect(c.audio.setUrlCalls, hasLength(1));
        final error = PlayerException(0, 'Cannot apply playback speed', 0);
        c.audio.speedError = error;
        pendingSpeed.completeError(error);
        time.flushMicrotasks();
        // Once _fail reports a terminal error, the awaiting _load must not
        // continue past _reconcileSpeed into loadUrl (or start audio).
        expect(c.audio.setUrlCalls, hasLength(1));
        expect(c.player.state.error, 'Cannot apply playback speed');
        expect(c.player.state.waitingForNetwork, isFalse);
        expect(c.player.state.playing, isFalse);
        expect(c.player.state.loading, isFalse);
        c.changes.add([ConnectivityResult.mobile]);
        time.elapse(const Duration(minutes: 11));
        expect(c.audio.setUrlCalls, hasLength(1));
        expect(c.audio.playCalls, 1);
        c.dispose();
      });
    },
  );
}
