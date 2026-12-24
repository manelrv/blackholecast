import 'dart:async';

import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_radio.dart';
import '../support/pump_app.dart';

final podcast = podcastOf('Alpha');
final first = episodeOf('One', duration: const Duration(minutes: 30));
final second = episodeOf('Two', duration: const Duration(minutes: 30));

/// A timer on fake time, with the fade set to [fadeSeconds], over a fake
/// player that plays [first].
void withFade(
  int fadeSeconds,
  void Function(
    FakeAsync async,
    SleepTimer timer,
    FakeEpisodePlayer player,
    FakePlaybackSettingsRepository settings,
  )
  body,
) {
  fakeAsync((async) {
    final player = FakeEpisodePlayer();
    final settings = FakePlaybackSettingsRepository(
      PlaybackSettings(sleepFadeSeconds: fadeSeconds),
    );
    final timer = SleepTimer(
      player,
      flush: () async {},
      now: () => async.getClock(DateTime(2026)).now(),
      settings: settings,
    );
    unawaited(player.play(podcast, first));
    async.flushMicrotasks();
    body(async, timer, player, settings);
    unawaited(timer.dispose());
    async.flushMicrotasks();
  });
}

void main() {
  group('timed', () {
    test('30 s: full volume, then a linear ramp, then pause, then 100 %', () {
      withFade(30, (async, timer, player, settings) {
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 4, seconds: 29));
        expect(player.volumeCalls, isEmpty, reason: 'nothing before the ramp');

        async.elapse(const Duration(seconds: 15)); // 16 s left
        expect(player.volumeCalls, isNotEmpty);
        expect(player.volumeCalls.last, closeTo(16 / 30, 0.01));

        async.elapse(const Duration(seconds: 10)); // 6 s left
        expect(player.volumeCalls.last, closeTo(6 / 30, 0.01));

        // Steps only go down and stay inside 0..1.
        for (var i = 1; i < player.volumeCalls.length; i++) {
          expect(player.volumeCalls[i], lessThan(player.volumeCalls[i - 1]));
        }
        expect(player.volumeCalls.every((v) => v >= 0 && v < 1), isTrue);
        expect(player.pauseCalls, 0);

        async.elapse(const Duration(seconds: 6));
        async.flushMicrotasks();
        expect(player.pauseCalls, 1);
        expect(player.state.playing, isFalse);
        expect(timer.state, const SleepTimerOff());
        // Pause first, volume back to 100 % after it, nothing later.
        expect(player.log.last, 'volume:1.0');
        expect(player.log[player.log.length - 2], 'pause');
        expect(player.volumeCalls.where((v) => v == 1.0), hasLength(1));
        final calls = player.volumeCalls.length;
        async.elapse(const Duration(minutes: 5));
        expect(player.volumeCalls, hasLength(calls));
      });
    });

    test('steps come every 250 ms', () {
      withFade(30, (async, timer, player, settings) {
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 4, seconds: 30));
        final before = player.volumeCalls.length;
        async.elapse(const Duration(seconds: 1));
        expect(player.volumeCalls.length - before, inInclusiveRange(3, 5));
      });
    });

    for (final seconds in [10, 30, 60]) {
      test('$seconds s fade starts $seconds s before the end', () {
        withFade(seconds, (async, timer, player, settings) {
          timer.start(const Duration(minutes: 5));
          async.elapse(Duration(minutes: 5, seconds: -seconds - 1));
          expect(player.volumeCalls, isEmpty);
          async.elapse(Duration(seconds: seconds ~/ 2 + 1));
          // Half way (give or take one step).
          expect(player.volumeCalls.last, closeTo(0.5, 0.05));
          async.elapse(Duration(seconds: seconds ~/ 2));
          async.flushMicrotasks();
          expect(player.pauseCalls, 1);
          expect(player.volumeCalls.last, 1.0);
        });
      });
    }

    test('Off: pauses at the deadline with no volume change at all', () {
      withFade(0, (async, timer, player, settings) {
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 5));
        async.flushMicrotasks();
        expect(player.pauseCalls, 1);
        expect(player.volumeCalls, isEmpty);
        expect(player.log, ['pause']);
      });
    });

    test('without a settings source it pauses immediately, as before', () {
      fakeAsync((async) {
        final player = FakeEpisodePlayer();
        final timer = SleepTimer(
          player,
          flush: () async {},
          now: () => async.getClock(DateTime(2026)).now(),
        );
        unawaited(player.play(podcast, first));
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 5));
        async.flushMicrotasks();
        expect(player.volumeCalls, isEmpty);
        expect(player.pauseCalls, 1);
        unawaited(timer.dispose());
        async.flushMicrotasks();
      });
    });

    test('the setting is read while the ramp runs, so a change applies', () {
      withFade(30, (async, timer, player, settings) {
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 4, seconds: 40));
        expect(player.volumeCalls.last, lessThan(1));
        unawaited(settings.setSleepFadeSeconds(0));
        async.elapse(const Duration(seconds: 1));
        expect(player.volumeCalls.last, 1.0);
        async.elapse(const Duration(seconds: 19));
        async.flushMicrotasks();
        expect(player.pauseCalls, 1, reason: 'pause at the deadline as today');
      });
    });

    test('paused when the ramp would start: the volume is not touched', () {
      withFade(30, (async, timer, player, settings) {
        timer.start(const Duration(minutes: 5));
        unawaited(player.pause());
        async.elapse(const Duration(minutes: 4, seconds: 50));
        expect(player.volumeCalls, isEmpty);
      });
    });

    test('a station fades like an episode', () {
      withFade(30, (async, timer, player, settings) {
        unawaited(player.playStation(stationOf('a')));
        async.flushMicrotasks();
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 4, seconds: 45));
        expect(player.volumeCalls.last, closeTo(15 / 30, 0.01));
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();
        expect(player.pauseCalls, 1);
        expect(player.volumeCalls.last, 1.0);
      });
    });

    group('cancelled by an action that keeps listening', () {
      /// Runs the timer into the ramp, then [act], and checks the volume is
      /// back at 100 % at once and that the ramp does not restart.
      void cancelsRamp(
        String name,
        void Function(SleepTimer timer, FakeEpisodePlayer player) act,
      ) {
        test(name, () {
          withFade(30, (async, timer, player, settings) {
            timer.start(const Duration(minutes: 5));
            async.elapse(const Duration(minutes: 4, seconds: 45));
            expect(player.volumeCalls.last, lessThan(1));
            act(timer, player);
            async.flushMicrotasks();
            expect(player.volumeCalls.last, 1.0);
            final calls = player.volumeCalls.length;
            // Nothing lowers it again while the timer stays as it was.
            async.elapse(const Duration(seconds: 3));
            expect(player.volumeCalls, hasLength(calls));
          });
        });
      }

      cancelsRamp('pause', (timer, player) {
        unawaited(player.pause());
      });
      cancelsRamp('seek (skip forward or back)', (timer, player) {
        unawaited(player.seek(const Duration(minutes: 3)));
      });
      cancelsRamp('another item starts', (timer, player) {
        unawaited(player.play(podcast, second));
      });
      cancelsRamp('a station starts', (timer, player) {
        unawaited(player.playStation(stationOf('b')));
      });
      cancelsRamp('the timer is turned off', (timer, player) {
        timer.cancel();
      });

      test('pause, then play again: still 100 %', () {
        withFade(30, (async, timer, player, settings) {
          timer.start(const Duration(minutes: 5));
          async.elapse(const Duration(minutes: 4, seconds: 45));
          unawaited(player.pause());
          async.flushMicrotasks();
          unawaited(player.resume());
          async.elapse(const Duration(seconds: 2));
          expect(player.volumeCalls.last, 1.0);
        });
      });

      test('adding minutes restores 100 % and the new deadline fades', () {
        withFade(30, (async, timer, player, settings) {
          timer.start(const Duration(minutes: 5));
          async.elapse(const Duration(minutes: 4, seconds: 45));
          timer.start(const Duration(minutes: 10));
          async.flushMicrotasks();
          expect(player.volumeCalls.last, 1.0);
          final calls = player.volumeCalls.length;
          async.elapse(const Duration(minutes: 9));
          expect(player.volumeCalls, hasLength(calls));
          async.elapse(
            const Duration(minutes: 1) - const Duration(seconds: 10),
          );
          expect(player.volumeCalls.last, closeTo(10 / 30, 0.01));
          async.elapse(const Duration(seconds: 10));
          async.flushMicrotasks();
          expect(player.pauseCalls, 1);
          expect(player.volumeCalls.last, 1.0);
        });
      });

      test('switching to end of episode restores 100 %', () {
        withFade(30, (async, timer, player, settings) {
          timer.start(const Duration(minutes: 5));
          async.elapse(const Duration(minutes: 4, seconds: 45));
          timer.startAtEndOfEpisode();
          async.flushMicrotasks();
          expect(player.volumeCalls.last, 1.0);
        });
      });
    });

    test('disposed in the middle of the ramp: volume back to 100 %', () {
      fakeAsync((async) {
        final player = FakeEpisodePlayer();
        final timer = SleepTimer(
          player,
          flush: () async {},
          now: () => async.getClock(DateTime(2026)).now(),
          settings: FakePlaybackSettingsRepository(),
        );
        unawaited(player.play(podcast, first));
        async.flushMicrotasks();
        timer.start(const Duration(minutes: 5));
        async.elapse(const Duration(minutes: 4, seconds: 45));
        expect(player.volumeCalls.last, lessThan(1));
        unawaited(timer.dispose());
        async.flushMicrotasks();
        expect(player.volumeCalls.last, 1.0);
      });
    });
  });

  group('end of episode', () {
    /// The loaded episode is 30 min long and plays at [position].
    void play(FakeAsync async, FakeEpisodePlayer player, Duration position) {
      player.emit(
        player.state.copyWith(
          position: position,
          duration: const Duration(minutes: 30),
        ),
      );
      async.flushMicrotasks();
    }

    test('the ramp starts 30 s before the end, then pause, then 100 %', () {
      withFade(30, (async, timer, player, settings) {
        play(async, player, const Duration(minutes: 10));
        timer.startAtEndOfEpisode();
        play(async, player, const Duration(minutes: 29, seconds: 29));
        expect(player.volumeCalls, isEmpty);

        play(async, player, const Duration(minutes: 29, seconds: 45));
        expect(player.volumeCalls.last, closeTo(15 / 30, 0.01));
        play(async, player, const Duration(minutes: 29, seconds: 57));
        expect(player.volumeCalls.last, closeTo(3 / 30, 0.01));
        expect(player.pauseCalls, 0);

        player.emit(
          player.state.copyWith(
            position: const Duration(minutes: 30),
            playing: false,
            completed: true,
          ),
        );
        async.flushMicrotasks();
        expect(player.pauseCalls, 1);
        expect(player.log.last, 'volume:1.0');
        expect(player.log[player.log.length - 2], 'pause');
        expect(timer.state, const SleepTimerOff());
      });
    });

    test('the remaining time counts at the playback speed', () {
      withFade(30, (async, timer, player, settings) {
        timer.startAtEndOfEpisode();
        player.emit(
          player.state.copyWith(
            position: const Duration(minutes: 29),
            duration: const Duration(minutes: 30),
            speed: 2,
          ),
        );
        async.flushMicrotasks();
        // 60 s of media at 2x is 30 s of listening: the ramp starts there.
        expect(player.volumeCalls, isEmpty);
        player.emit(
          player.state.copyWith(
            position: const Duration(minutes: 29, seconds: 30),
          ),
        );
        async.flushMicrotasks();
        expect(player.volumeCalls.last, closeTo(15 / 30, 0.01));
      });
    });

    test('less than the fade left when set: ramps over what remains', () {
      withFade(30, (async, timer, player, settings) {
        play(async, player, const Duration(minutes: 29, seconds: 40));
        timer.startAtEndOfEpisode();
        play(async, player, const Duration(minutes: 29, seconds: 40));
        expect(player.volumeCalls, isEmpty, reason: 'no jump down when set');
        play(async, player, const Duration(minutes: 29, seconds: 50));
        expect(player.volumeCalls.last, closeTo(0.5, 0.01));
      });
    });

    for (final seconds in [10, 60]) {
      test('$seconds s fade starts $seconds s before the end', () {
        withFade(seconds, (async, timer, player, settings) {
          play(async, player, const Duration(minutes: 10));
          timer.startAtEndOfEpisode();
          play(async, player, Duration(minutes: 30, seconds: -seconds - 1));
          expect(player.volumeCalls, isEmpty);
          play(async, player, Duration(minutes: 30, seconds: -seconds ~/ 2));
          expect(player.volumeCalls.last, closeTo(0.5, 0.01));
        });
      });
    }

    test('Off: completion pauses with no volume change at all', () {
      withFade(0, (async, timer, player, settings) {
        play(async, player, const Duration(minutes: 10));
        timer.startAtEndOfEpisode();
        play(async, player, const Duration(minutes: 29, seconds: 50));
        player.emit(player.state.copyWith(playing: false, completed: true));
        async.flushMicrotasks();
        expect(player.pauseCalls, 1);
        expect(player.volumeCalls, isEmpty);
      });
    });

    test('seek and pause inside the ramp restore 100 %', () {
      withFade(30, (async, timer, player, settings) {
        play(async, player, const Duration(minutes: 10));
        timer.startAtEndOfEpisode();
        play(async, player, const Duration(minutes: 29, seconds: 45));
        expect(player.volumeCalls.last, lessThan(1));
        unawaited(player.seek(const Duration(minutes: 29, seconds: 40)));
        async.flushMicrotasks();
        expect(player.volumeCalls.last, 1.0);
        // The ramp stays off for this timer while still inside the window.
        play(async, player, const Duration(minutes: 29, seconds: 50));
        expect(player.volumeCalls.last, 1.0);

        // Back out of the window: the ramp works again at the end.
        unawaited(player.seek(const Duration(minutes: 20)));
        async.flushMicrotasks();
        play(async, player, const Duration(minutes: 29, seconds: 45));
        expect(player.volumeCalls.last, closeTo(0.5, 0.01));
        unawaited(player.pause());
        async.flushMicrotasks();
        expect(player.volumeCalls.last, 1.0);
      });
    });

    test('another episode starting clears the timer and restores 100 %', () {
      withFade(30, (async, timer, player, settings) {
        play(async, player, const Duration(minutes: 10));
        timer.startAtEndOfEpisode();
        play(async, player, const Duration(minutes: 29, seconds: 45));
        unawaited(player.play(podcast, second));
        async.flushMicrotasks();
        expect(timer.state, const SleepTimerOff());
        expect(player.volumeCalls.last, 1.0);
      });
    });

    test('a station never fades on end of episode (it has no end)', () {
      withFade(30, (async, timer, player, settings) {
        unawaited(player.playStation(stationOf('a')));
        async.flushMicrotasks();
        timer.startAtEndOfEpisode();
        player.emit(
          player.state.copyWith(
            position: const Duration(minutes: 29, seconds: 50),
            duration: const Duration(minutes: 30),
          ),
        );
        async.flushMicrotasks();
        expect(player.volumeCalls, isEmpty);
      });
    });
  });

  test('a pause with no timer touches no volume', () {
    withFade(30, (async, timer, player, settings) {
      unawaited(player.pause());
      async.elapse(const Duration(minutes: 5));
      expect(player.volumeCalls, isEmpty);
    });
  });
}
