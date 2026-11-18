import 'dart:async';

import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/pump_app.dart';

const sleepMinutes = [5, 10, 15, 30, 45, 60];

final podcast = podcastOf('Alpha');
final first = episodeOf('One', duration: const Duration(minutes: 30));
final second = episodeOf('Two', duration: const Duration(minutes: 30));

/// Runs [body] with a timer on fake time over a fake player that plays
/// [first]. [flushes] records the pause count seen by every flush.
void withTimer(
  void Function(
    FakeAsync async,
    SleepTimer timer,
    FakeEpisodePlayer player,
    List<int> flushes,
  )
  body,
) {
  fakeAsync((async) {
    final player = FakeEpisodePlayer();
    final flushes = <int>[];
    final timer = SleepTimer(
      player,
      flush: () async => flushes.add(player.pauseCalls),
      now: () => async.getClock(DateTime(2026)).now(),
    );
    unawaited(player.play(podcast, first));
    async.flushMicrotasks();
    body(async, timer, player, flushes);
    unawaited(timer.dispose());
    async.flushMicrotasks();
  });
}

void main() {
  test('starts off', () {
    withTimer((async, timer, player, flushes) {
      expect(timer.state, const SleepTimerOff());
    });
  });

  for (final minutes in sleepMinutes) {
    test(
      '$minutes minutes: fires once at the end, pauses, flushes, clears',
      () {
        withTimer((async, timer, player, flushes) {
          final seen = <SleepTimerState>[];
          timer.states.listen(seen.add);
          timer.start(Duration(minutes: minutes));
          async.flushMicrotasks();
          expect(timer.state, SleepTimerCountdown(Duration(minutes: minutes)));

          async.elapse(Duration(minutes: minutes) - const Duration(seconds: 1));
          expect(player.pauseCalls, 0);
          expect(flushes, isEmpty);
          expect(timer.state, const SleepTimerCountdown(Duration(seconds: 1)));

          async.elapse(const Duration(seconds: 1));
          async.flushMicrotasks();
          expect(player.pauseCalls, 1);
          // The pause happened before the flush saved the position.
          expect(flushes, [1]);
          expect(player.state.playing, isFalse);
          expect(timer.state, const SleepTimerOff());
          expect(seen.last, const SleepTimerOff());

          async.elapse(const Duration(hours: 2));
          expect(player.pauseCalls, 1);
          expect(flushes, [1]);
        });
      },
    );
  }

  test('the remaining time counts down second by second', () {
    withTimer((async, timer, player, flushes) {
      final seen = <Duration>[];
      timer.states.listen((s) {
        if (s is SleepTimerCountdown) seen.add(s.remaining);
      });
      timer.start(const Duration(seconds: 3));
      async.elapse(const Duration(seconds: 3));
      async.flushMicrotasks();
      expect(seen, [
        const Duration(seconds: 3),
        const Duration(seconds: 2),
        const Duration(seconds: 1),
      ]);
    });
  });

  test('cancel stops the timer: nothing fires', () {
    withTimer((async, timer, player, flushes) {
      timer.start(const Duration(minutes: 5));
      async.elapse(const Duration(minutes: 2));
      timer.cancel();
      expect(timer.state, const SleepTimerOff());
      async.elapse(const Duration(hours: 1));
      async.flushMicrotasks();
      expect(player.pauseCalls, 0);
      expect(flushes, isEmpty);
      expect(player.state.playing, isTrue);
    });
  });

  test('cancel while off does nothing', () {
    withTimer((async, timer, player, flushes) {
      timer.cancel();
      expect(timer.state, const SleepTimerOff());
    });
  });

  test('starting again replaces the running timer', () {
    withTimer((async, timer, player, flushes) {
      timer.start(const Duration(minutes: 5));
      async.elapse(const Duration(minutes: 2));
      timer.start(const Duration(minutes: 10));
      async.elapse(const Duration(minutes: 5));
      expect(player.pauseCalls, 0, reason: 'the first deadline is gone');
      async.elapse(const Duration(minutes: 5));
      async.flushMicrotasks();
      expect(player.pauseCalls, 1);
    });
  });

  test('end of episode: waits for the completion, then pauses and clears', () {
    withTimer((async, timer, player, flushes) {
      timer.startAtEndOfEpisode();
      expect(timer.state, const SleepTimerEndOfEpisode());

      async.elapse(const Duration(hours: 3));
      player.emit(player.state.copyWith(position: const Duration(minutes: 29)));
      async.flushMicrotasks();
      expect(player.pauseCalls, 0);
      expect(timer.state, const SleepTimerEndOfEpisode());

      player.emit(player.state.copyWith(playing: false, completed: true));
      async.flushMicrotasks();
      expect(player.pauseCalls, 1);
      expect(flushes, [1]);
      expect(timer.state, const SleepTimerOff());
    });
  });

  test('end of episode fire is remembered for the load that completed', () {
    withTimer((async, timer, player, flushes) {
      final loadId = player.state.loadId;
      expect(timer.firedAtEndOfEpisode(loadId), isFalse);
      timer.startAtEndOfEpisode();
      expect(timer.firedAtEndOfEpisode(loadId), isFalse);
      player.emit(player.state.copyWith(playing: false, completed: true));
      async.flushMicrotasks();
      expect(timer.state, const SleepTimerOff());
      expect(timer.firedAtEndOfEpisode(loadId), isTrue);
      expect(timer.firedAtEndOfEpisode(loadId + 1), isFalse);
    });
  });

  test('a countdown that fires is not an end of episode fire', () {
    withTimer((async, timer, player, flushes) {
      timer.start(const Duration(minutes: 5));
      async.elapse(const Duration(minutes: 5));
      async.flushMicrotasks();
      expect(timer.firedAtEndOfEpisode(player.state.loadId), isFalse);
    });
  });

  test('end of episode fires once even if the state repeats', () {
    withTimer((async, timer, player, flushes) {
      timer.startAtEndOfEpisode();
      player.emit(player.state.copyWith(playing: false, completed: true));
      player.emit(player.state.copyWith(position: const Duration(minutes: 30)));
      async.flushMicrotasks();
      expect(player.pauseCalls, 1);
      expect(flushes, [1]);
    });
  });

  test('end of episode is cleared when another episode is played', () {
    withTimer((async, timer, player, flushes) {
      timer.startAtEndOfEpisode();
      unawaited(player.play(podcast, second));
      async.flushMicrotasks();
      expect(timer.state, const SleepTimerOff());

      player.emit(player.state.copyWith(playing: false, completed: true));
      async.flushMicrotasks();
      expect(player.pauseCalls, 0);
      expect(flushes, isEmpty);
    });
  });

  test('end of episode survives replaying the same episode', () {
    withTimer((async, timer, player, flushes) {
      timer.startAtEndOfEpisode();
      unawaited(player.play(podcast, first));
      async.flushMicrotasks();
      expect(timer.state, const SleepTimerEndOfEpisode());
    });
  });

  test('a countdown keeps running when another episode is played', () {
    withTimer((async, timer, player, flushes) {
      timer.start(const Duration(minutes: 5));
      unawaited(player.play(podcast, second));
      async.elapse(const Duration(minutes: 5));
      async.flushMicrotasks();
      expect(player.pauseCalls, 1);
      expect(timer.state, const SleepTimerOff());
    });
  });

  test('switching from a countdown to end of episode drops the countdown', () {
    withTimer((async, timer, player, flushes) {
      timer.start(const Duration(minutes: 5));
      timer.startAtEndOfEpisode();
      async.elapse(const Duration(minutes: 10));
      async.flushMicrotasks();
      expect(player.pauseCalls, 0);
      expect(timer.state, const SleepTimerEndOfEpisode());
    });
  });

  test('a completion without the timer set does nothing', () {
    withTimer((async, timer, player, flushes) {
      player.emit(player.state.copyWith(playing: false, completed: true));
      async.flushMicrotasks();
      expect(player.pauseCalls, 0);
      expect(flushes, isEmpty);
    });
  });

  test('dispose cancels a pending countdown', () {
    withTimer((async, timer, player, flushes) {
      timer.start(const Duration(minutes: 5));
      unawaited(timer.dispose());
      async.elapse(const Duration(minutes: 10));
      async.flushMicrotasks();
      expect(player.pauseCalls, 0);
    });
  });
}
