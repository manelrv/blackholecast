import 'dart:async';

import 'package:blackholecast/domain/listening_stats_accumulator.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_listening_stats_repository.dart';

final feed = Uri.parse('https://x.test/f');
final otherFeed = Uri.parse('https://y.test/f');
final podcast = Podcast(feedUrl: feed, title: 'P');
final other = Podcast(feedUrl: otherFeed, title: 'Q');

Episode episode(String id) => Episode(
  guid: id,
  title: 'Title $id',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
);

void main() {
  late FakeEpisodePlayer player;
  late FakeListeningStatsRepository repo;
  late ListeningStatsAccumulator stats;
  late DateTime clock;
  final a = episode('A');
  final b = episode('B');
  const day = '2026-05-01';

  Duration s(int seconds) => Duration(seconds: seconds);

  /// Playback advances by [media] seconds of the episode while [wall] seconds
  /// of the clock pass, as the player reports it.
  Future<void> step(int media, {num? wall}) async {
    final speed = player.state.speed;
    clock = clock.add(
      Duration(milliseconds: ((wall ?? media / speed) * 1000).round()),
    );
    player.emit(
      player.state.copyWith(position: player.state.position + s(media)),
    );
    await pumpEventQueue();
  }

  /// Plays [seconds] of media in steps of at most 5 s.
  Future<void> playFor(int seconds) async {
    var left = seconds;
    while (left > 0) {
      final n = left < 5 ? left : 5;
      await step(n);
      left -= n;
    }
  }

  Future<void> start(Podcast p, Episode e) async {
    await player.play(p, e);
    await pumpEventQueue();
  }

  /// The sum of everything written, `[listened, speedSaved, skipSaved]` in ms.
  List<int> written([String d = day, Uri? f]) =>
      repo.totals[(d, f ?? feed)] ?? [0, 0, 0];

  /// The trim time written for a day and feed, in ms.
  int trimWritten([String d = day, Uri? f]) =>
      repo.trimTotals[(d, f ?? feed)] ?? 0;

  setUp(() {
    clock = DateTime(2026, 5, 1, 10);
    player = FakeEpisodePlayer();
    repo = FakeListeningStatsRepository();
    stats = ListeningStatsAccumulator(player, repo, now: () => clock);
  });
  tearDown(() => stats.dispose());

  test('29 s of playback at 1x is not written yet', () async {
    await start(podcast, a);
    await playFor(29);
    expect(repo.addCalls, 0);
  });

  test(
    '30 s of playback at 1x is written: 30 s listened, nothing saved',
    () async {
      await start(podcast, a);
      await playFor(30);
      expect(repo.batches, hasLength(1));
      expect(written(), [30000, 0, 0]);
    },
  );

  test('at 2x, 30 s of media is 15 s listened and 15 s saved', () async {
    await player.setSpeed(2);
    await start(podcast, a);
    await playFor(30);
    await player.pause();
    await pumpEventQueue();
    expect(written(), [15000, 15000, 0]);
  });

  test('at 0.5x nothing is saved and the wall time is counted', () async {
    await player.setSpeed(0.5);
    await start(podcast, a);
    await playFor(5);
    await stats.flush();
    expect(written(), [10000, 0, 0]);
  });

  test('a seek never counts, nor the jump it makes', () async {
    await start(podcast, a);
    await playFor(10);
    await player.seek(s(600));
    await pumpEventQueue();
    await playFor(5);
    await stats.flush();
    expect(written(), [15000, 0, 0]);
  });

  test('loading and rebuffering never count', () async {
    await start(podcast, a);
    player.emit(player.state.copyWith(loading: true, position: s(20)));
    await pumpEventQueue();
    await step(5, wall: 5);
    player.emit(player.state.copyWith(loading: false));
    await playFor(5);
    await stats.flush();
    expect(written(), [5000, 0, 0]);
  });

  test('time while paused never counts', () async {
    await start(podcast, a);
    await playFor(5);
    await player.pause();
    clock = clock.add(const Duration(minutes: 5));
    player.emit(player.state.copyWith(position: s(5)));
    await pumpEventQueue();
    await player.resume();
    await pumpEventQueue();
    await playFor(5);
    await stats.flush();
    expect(written(), [10000, 0, 0]);
  });

  test('the step that reports a pause still counts, and is written', () async {
    await start(podcast, a);
    await playFor(10);
    clock = clock.add(s(4));
    player.emit(player.state.copyWith(playing: false, position: s(14)));
    await pumpEventQueue();
    expect(written(), [14000, 0, 0]);
  });

  test('an error step does not count', () async {
    await start(podcast, a);
    await playFor(5);
    clock = clock.add(s(5));
    player.emit(player.state.copyWith(position: s(10), error: 'boom'));
    await pumpEventQueue();
    await stats.flush();
    expect(written(), [5000, 0, 0]);
  });

  test('a skipped intro adds its seconds to skip_saved', () async {
    await start(podcast, a);
    // The intro is skipped while the load settles: the jump is not playback.
    player.emit(
      player.state.copyWith(loading: true, position: s(30), skipped: s(30)),
    );
    await pumpEventQueue();
    await stats.flush();
    expect(written(), [0, 0, 30000]);
  });

  test('a skipped outro counts once, even with the player paused', () async {
    await start(podcast, a);
    await playFor(5);
    player.emit(
      player.state.copyWith(completed: true, playing: false, skipped: s(60)),
    );
    await pumpEventQueue();
    player.emit(player.state.copyWith(position: s(9)));
    await pumpEventQueue();
    expect(written(), [5000, 0, 60000]);
  });

  test(
    'a new load never counts the skipped time of the old one again',
    () async {
      await start(podcast, a);
      player.emit(player.state.copyWith(skipped: s(30)));
      await pumpEventQueue();
      await start(podcast, b);
      await playFor(5);
      await stats.flush();
      expect(written(), [5000, 0, 30000]);
    },
  );

  test('writes at most every 30 s while playing', () async {
    await start(podcast, a);
    await playFor(30);
    expect(repo.batches, hasLength(1));
    await playFor(25);
    expect(repo.batches, hasLength(1));
    await playFor(5);
    expect(repo.batches, hasLength(2));
    expect(written(), [60000, 0, 0]);
  });

  test('another load writes what was counted', () async {
    await start(podcast, a);
    await playFor(10);
    expect(repo.addCalls, 0);
    await start(other, b);
    expect(written(), [10000, 0, 0]);
    await playFor(5);
    await stats.flush();
    expect(written(day, otherFeed), [5000, 0, 0]);
  });

  test('flush() writes what is pending, once', () async {
    await start(podcast, a);
    await playFor(10);
    await stats.flush();
    await stats.flush();
    expect(repo.batches, hasLength(1));
    expect(written(), [10000, 0, 0]);
  });

  test('dispose writes what is pending', () async {
    await start(podcast, a);
    await playFor(10);
    await stats.dispose();
    expect(written(), [10000, 0, 0]);
  });

  test('listening across midnight lands on both local days', () async {
    clock = DateTime(2026, 5, 1, 23, 59, 50);
    await start(podcast, a);
    await playFor(10);
    await playFor(10);
    await stats.flush();
    // The step that ends at 23:59:55 is May 1st, the three after it May 2nd.
    expect(written('2026-05-01'), [5000, 0, 0]);
    expect(written('2026-05-02'), [15000, 0, 0]);
  });

  test(
    'a failed write is retried with the next flush, nothing is lost',
    () async {
      repo.addError = StateError('disk full');
      await start(podcast, a);
      await playFor(30);
      expect(repo.addCalls, 1);
      expect(repo.batches, isEmpty);
      await playFor(10);
      await stats.flush();
      expect(repo.addCalls, greaterThan(1));
      expect(repo.batches, isEmpty);
      repo.addError = null;
      await playFor(5);
      await stats.flush();
      expect(written(), [45000, 0, 0]);
    },
  );

  test('a write that is still failing never throws to the caller', () async {
    repo.addError = StateError('disk full');
    await start(podcast, a);
    await playFor(10);
    await expectLater(stats.flush(), completes);
  });

  test('sub-millisecond remainders are carried, not lost', () async {
    await player.setSpeed(3);
    await start(podcast, a);
    // 1 s of media at 3x is 333.33 ms: three of them make exactly 1 s.
    for (var i = 0; i < 3; i++) {
      await step(1, wall: 1 / 3);
    }
    await stats.flush();
    expect(written()[0], inInclusiveRange(999, 1000));
    expect(written()[1], inInclusiveRange(1999, 2000));
  });

  group('flush timer', () {
    FakeEpisodePlayer? fakePlayer;
    FakeListeningStatsRepository? fakeRepo;

    /// Runs [body] in fake time with a fresh accumulator on the real clock
    /// of the zone, and disposes it at the end.
    void inFakeTime(
      void Function(
        FakeAsync async,
        FakeEpisodePlayer player,
        FakeListeningStatsRepository repo,
        ListeningStatsAccumulator stats,
      )
      body,
    ) {
      fakeAsync((async) {
        final p = fakePlayer = FakeEpisodePlayer();
        final r = fakeRepo = FakeListeningStatsRepository();
        final acc = ListeningStatsAccumulator(
          p,
          r,
          now: () => async.getClock(DateTime(2026, 5, 1, 10)).now(),
        );
        body(async, p, r, acc);
        unawaited(acc.dispose());
        async.flushMicrotasks();
      });
    }

    test('time counted before playback stalls is written 30 s later', () {
      inFakeTime((async, p, r, acc) {
        unawaited(p.play(podcast, a));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 5));
        p.emit(p.state.copyWith(position: const Duration(seconds: 5)));
        async.flushMicrotasks();
        expect(r.addCalls, 0);

        // No further state at all.
        async.elapse(const Duration(seconds: 29));
        expect(r.addCalls, 0);
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(r.totals[('2026-05-01', feed)], [5000, 0, 0]);
        expect(r.addCalls, 1);

        // Nothing pending: no timer writes again.
        async.elapse(const Duration(minutes: 5));
        async.flushMicrotasks();
        expect(r.addCalls, 1);
      });
      expect(fakePlayer, isNotNull);
      expect(fakeRepo, isNotNull);
    });

    test('a flush cancels the timer', () {
      inFakeTime((async, p, r, acc) {
        unawaited(p.play(podcast, a));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 5));
        p.emit(p.state.copyWith(position: const Duration(seconds: 5)));
        async.flushMicrotasks();
        expect(async.pendingTimers, hasLength(1));
        unawaited(acc.flush());
        expect(async.pendingTimers, isEmpty);
        async.flushMicrotasks();
        expect(r.addCalls, 1);
        async.elapse(const Duration(minutes: 5));
        async.flushMicrotasks();
        expect(r.addCalls, 1);
      });
    });

    test('dispose cancels the timer', () {
      fakeAsync((async) {
        final p = FakeEpisodePlayer();
        final r = FakeListeningStatsRepository();
        final acc = ListeningStatsAccumulator(
          p,
          r,
          now: () => async.getClock(DateTime(2026, 5, 1, 10)).now(),
        );
        unawaited(p.play(podcast, a));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 5));
        p.emit(p.state.copyWith(position: const Duration(seconds: 5)));
        async.flushMicrotasks();
        expect(async.pendingTimers, hasLength(1));
        // (Awaiting the subscription's cancel never completes in fake time.)
        unawaited(acc.dispose());
        expect(async.pendingTimers, isEmpty);
      });
    });
  });

  group('silence trimming', () {
    /// Playback advances by [media] seconds of source time, of which [trim]
    /// seconds were removed by trimming; the clock passes what was played.
    Future<void> trimStep(int media, int trim) async {
      final speed = player.state.speed;
      clock = clock.add(
        Duration(milliseconds: (((media - trim) / speed) * 1000).round()),
      );
      player.emit(
        player.state.copyWith(
          position: player.state.position + s(media),
          trimmed: player.state.trimmed + s(trim),
        ),
      );
      await pumpEventQueue();
    }

    test('the trimmed time is not listened nor speed-saved', () async {
      await start(podcast, a);
      // 30 s of source, 6 s removed: 24 s were played.
      for (var i = 0; i < 6; i++) {
        await trimStep(5, 1);
      }
      await stats.flush();
      expect(written(), [24000, 0, 0]);
    });

    test('at 2x the speed saving is computed on the played time', () async {
      await player.setSpeed(2);
      await start(podcast, a);
      for (var i = 0; i < 6; i++) {
        await trimStep(5, 1);
      }
      await stats.flush();
      // 24 s played at 2x: 12 s listened, 12 s saved.
      expect(written(), [12000, 12000, 0]);
    });

    test('the removed time is written as trim_saved with the day', () async {
      await start(podcast, a);
      expect(stats.trimSaved, Duration.zero);
      for (var i = 0; i < 6; i++) {
        await trimStep(5, 1);
      }
      await stats.flush();
      expect(stats.trimSaved, s(6));
      expect(trimWritten(), 6000);
      expect(written(), [24000, 0, 0]);
    });

    test('trim saved of another podcast goes to its own row', () async {
      await start(podcast, a);
      await trimStep(5, 2);
      await start(other, b);
      await trimStep(5, 1);
      await stats.flush();
      expect(trimWritten(day, feed), 2000);
      expect(trimWritten(day, otherFeed), 1000);
    });

    test('a step that trims everything counts no playback', () async {
      await start(podcast, a);
      await trimStep(5, 5);
      await stats.flush();
      expect(written(), [0, 0, 0]);
      expect(trimWritten(), 5000);
      expect(stats.trimSaved, s(5));
    });

    test('without trimming nothing changes', () async {
      await start(podcast, a);
      await playFor(30);
      expect(written(), [30000, 0, 0]);
      expect(stats.trimSaved, Duration.zero);
    });

    test('trimmed time of another load counts from its own start', () async {
      await start(podcast, a);
      await trimStep(5, 2);
      await start(podcast, b);
      await trimStep(5, 1);
      expect(stats.trimSaved, s(3));
    });

    test('trimmed arriving before the position advance is carried', () async {
      await start(podcast, a);
      // Trimmed +2 s alone, then the position moves 8 s: 6 s were played.
      player.emit(player.state.copyWith(trimmed: s(2)));
      await pumpEventQueue();
      await step(8, wall: 6);
      await stats.flush();
      expect(written(), [6000, 0, 0]);
      expect(stats.trimSaved, s(2));
    });

    test('trimmed arriving after the position advance is carried', () async {
      await start(podcast, a);
      await step(8, wall: 6);
      player.emit(player.state.copyWith(trimmed: s(2)));
      await pumpEventQueue();
      await step(2, wall: 0);
      await stats.flush();
      // 10 s of source, 2 s of it removed: the late trim takes the last 2 s.
      expect(written(), [8000, 0, 0]);
      expect(stats.trimSaved, s(2));
    });

    test('a trim that arrives late, before playback stops, still corrects '
        'the listened time', () async {
      await start(podcast, a);
      await step(8, wall: 8);
      player.emit(player.state.copyWith(trimmed: s(2)));
      await pumpEventQueue();
      await player.pause();
      await pumpEventQueue();
      await stats.flush();
      expect(written(), [6000, 0, 0]);
      expect(stats.trimSaved, s(2));
    });

    test('the late-trim correction follows the speed', () async {
      await player.setSpeed(2);
      await start(podcast, a);
      await step(8);
      player.emit(player.state.copyWith(trimmed: s(2)));
      await pumpEventQueue();
      await player.pause();
      await pumpEventQueue();
      await stats.flush();
      // 8 s of media at 2x: 4 s listened, 4 saved; 2 s of it was trimmed.
      expect(written(), [3000, 3000, 0]);
    });

    test('a late trim is settled once: playback that goes on absorbs it, '
        'a later stop does not take it again', () async {
      await start(podcast, a);
      await step(8, wall: 8);
      player.emit(player.state.copyWith(trimmed: s(2)));
      await pumpEventQueue();
      await step(2, wall: 0);
      await player.pause();
      await pumpEventQueue();
      await stats.flush();
      expect(written(), [8000, 0, 0]);
    });

    test('carried trim never makes listened time negative', () async {
      await start(podcast, a);
      player.emit(player.state.copyWith(trimmed: s(5)));
      await pumpEventQueue();
      await step(2, wall: 0);
      await step(3, wall: 0);
      await stats.flush();
      expect(written(), [0, 0, 0]);
    });
  });

  test('source time partitions into all four counters', () async {
    await player.setSpeed(2);
    await start(podcast, a);
    player.emit(
      player.state.copyWith(position: s(5), skipped: s(5), loading: true),
    );
    player.emit(player.state.copyWith(loading: false));
    player.emit(player.state.copyWith(trimmed: s(7)));
    await step(21, wall: 7);
    await player.pause();
    await pumpEventQueue();
    await stats.flush();
    expect([...written(), trimWritten()], [7000, 7000, 5000, 7000]);
  });
}
