import 'dart:async';

import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations_en.dart';
import 'package:blackholecast/ui/player/playback_error_text.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

class _Network implements NetworkStatus {
  final changes = StreamController<NetworkType>();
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
    void Function(FakeAsync, ControlledAudio, JustAudioEpisodePlayer, _Network)
    check, {
    bool networkError = true,
  }) {
    fakeAsync((time) {
      final audio = ControlledAudio()..dataOnLoad = true;
      final network = _Network();
      final player = JustAudioEpisodePlayer(audio: audio, network: network);
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      audio.setUrlCompleters.single.complete(duration);
      time.flushMicrotasks();
      audio.positionCtl.add(old);
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      time.flushMicrotasks();
      expect(player.state.audioStarted, isTrue);
      expect(player.state.playing, isTrue);
      network.changes.add(NetworkType.none);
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
      if (networkError) {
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
      check(time, audio, player, network);
      unawaited(player.dispose());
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

  test('network failure shows Play and manual retry starts exactly there', () {
    scenario((time, audio, player, network) {
      unawaited(player.resume());
      time.flushMicrotasks();
      expectRestart(time, audio, player);
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
    });
  });

  test('online just before ten minutes resumes exactly at the failure', () {
    scenario((time, audio, player, network) {
      time.elapse(const Duration(minutes: 9, seconds: 59));
      expect(audio.setUrlCalls, hasLength(1));
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expectRestart(time, audio, player);
    });
  });

  test('at ten minutes online leaves playback paused with the message', () {
    scenario((time, audio, player, network) {
      time.elapse(const Duration(minutes: 10));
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
    });
  });

  test('pause cancels auto-resume but keeps the failure position', () {
    scenario((time, audio, player, network) {
      unawaited(player.pause());
      time.flushMicrotasks();
      network.changes.add(NetworkType.mobile);
      time.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
      expect(player.state.playing, isFalse);
      expect(player.state.position, stopped);
      unawaited(player.play(podcast, first));
      time.flushMicrotasks();
      expectRestart(time, audio, player);
    });
  });

  test('media session stop cancels automatic resume', () {
    scenario((time, audio, player, network) {
      var flushes = 0;
      final handler = EpisodeAudioHandler(player, flush: () async => flushes++);
      unawaited(handler.stop());
      time.flushMicrotasks();
      network.changes.add(NetworkType.wifi);
      time.flushMicrotasks();
      expect(flushes, 1);
      expect(audio.setUrlCalls, hasLength(1));
      expect(audio.playCalls, 1);
      expect(player.state.playing, isFalse);
      expect(player.state.position, stopped);
      unawaited(handler.dispose());
    });
  });

  test('another episode cancels automatic resume', () {
    scenario((time, audio, player, network) {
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
    });
  });

  test('a non-network source error stays generic and does not auto-resume', () {
    scenario((time, audio, player, network) {
      expect(player.state.error, 'Unsupported format');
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
