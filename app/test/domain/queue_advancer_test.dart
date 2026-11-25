import 'dart:async';

import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

final alpha = podcastOf('Alpha');
final bravo = podcastOf('Bravo');
final current = episodeOf('Current');
final other = episodeOf('Other');
final q1 = episodeOf('Q1');
final q2 = episodeOf('Q2');
final q3 = episodeOf('Q3');

void main() {
  late FakeEpisodePlayer player;
  late FakeQueueRepository queue;
  late FakePlaybackSettingsRepository settings;
  late SleepTimer sleep;
  late QueueAdvancer advancer;
  late FakePodcastRepository podcasts;
  late FakeEpisodeStateRepository states;

  /// Builds the sleep timer and the advancer; the timer hears player events
  /// first, which is the order that needs the timer's own memory of its fire.
  void build() {
    sleep = SleepTimer(player, flush: () async {});
    advancer = QueueAdvancer(
      player: player,
      queue: queue,
      settings: settings,
      sleepTimer: sleep,
      podcasts: () => podcasts,
      states: () => states,
    );
  }

  /// [build] again after changing [queue] or [settings].
  Future<void> rebuild() async {
    await advancer.dispose();
    await sleep.dispose();
    build();
  }

  setUp(() {
    player = FakeEpisodePlayer();
    queue = FakeQueueRepository([(alpha, q1), (bravo, q2), (alpha, q3)]);
    settings = FakePlaybackSettingsRepository();
    podcasts = FakePodcastRepository();
    states = FakeEpisodeStateRepository();
    build();
  });
  tearDown(() async {
    await advancer.dispose();
    await sleep.dispose();
  });

  Future<void> playCurrent() async {
    await player.play(alpha, current);
    await pumpEventQueue();
  }

  Future<void> complete() async {
    player.emit(player.state.copyWith(playing: false, completed: true));
    await pumpEventQueue();
  }

  List<String> queued() => [for (final e in queue.current) e.episode.guid];
  List<String> played() => [for (final (_, e) in player.playCalls) e.guid];

  group('auto-advance', () {
    test('plays the first queued episode and removes it', () async {
      await playCurrent();
      await complete();
      expect(played(), ['Current', 'Q1']);
      expect(player.playCalls.last.$1.title, 'Alpha');
      expect(player.state.episode!.guid, 'Q1');
      expect(player.state.playing, isTrue);
      expect(queued(), ['Q2', 'Q3']);
    });

    test('keeps going, one episode per completion', () async {
      await playCurrent();
      await complete();
      await complete();
      await complete();
      expect(played(), ['Current', 'Q1', 'Q2', 'Q3']);
      expect(queued(), isEmpty);
    });

    test('an empty queue stops: nothing starts', () async {
      queue = FakeQueueRepository();
      await rebuild();
      await playCurrent();
      await complete();
      expect(played(), ['Current']);
      expect(player.state.completed, isTrue);
      expect(player.state.playing, isFalse);
      expect(queue.writes, isEmpty);
    });

    test('after the queue runs out the last completion stops', () async {
      queue = FakeQueueRepository([(alpha, q1)]);
      await rebuild();
      await playCurrent();
      await complete();
      await complete();
      expect(played(), ['Current', 'Q1']);
    });

    test('autoplay off: nothing starts and the queue is untouched', () async {
      await settings.setAutoplayQueue(false);
      await playCurrent();
      await complete();
      expect(played(), ['Current']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
      expect(queue.writes, isEmpty);
    });

    test('the setting is read at each completion', () async {
      await settings.setAutoplayQueue(false);
      await playCurrent();
      await complete();
      await settings.setAutoplayQueue(true);
      await player.play(alpha, current);
      await pumpEventQueue();
      await complete();
      expect(played(), ['Current', 'Current', 'Q1']);
    });

    test('a repeated completed state advances only once', () async {
      await playCurrent();
      final done = player.state.copyWith(playing: false, completed: true);
      player.emit(done);
      player.emit(done.copyWith(position: const Duration(minutes: 1)));
      await pumpEventQueue();
      expect(played(), ['Current', 'Q1']);
      expect(queued(), ['Q2', 'Q3']);
    });

    test('playing the same episode again can advance again', () async {
      await playCurrent();
      await complete();
      await player.play(alpha, current);
      await pumpEventQueue();
      await complete();
      expect(played(), ['Current', 'Q1', 'Current', 'Q2']);
    });

    test('does not advance when something else started meanwhile', () async {
      await playCurrent();
      final done = player.state.copyWith(playing: false, completed: true);
      player.emit(done);
      // The user taps another episode before the advance is decided.
      await player.play(bravo, other);
      await pumpEventQueue();
      expect(played(), ['Current', 'Other']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
    });

    test('an error is not a completion', () async {
      await playCurrent();
      player.emit(
        player.state.copyWith(error: StateError('x'), playing: false),
      );
      await pumpEventQueue();
      expect(played(), ['Current']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
    });

    test('no advance after dispose', () async {
      await playCurrent();
      await advancer.dispose();
      await complete();
      expect(played(), ['Current']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
    });

    test('a failing queue read stops quietly', () async {
      await playCurrent();
      queue.error = StateError('db');
      await complete();
      expect(played(), ['Current']);
    });
  });

  group('sleep timer', () {
    test('end of episode stops instead of advancing', () async {
      await playCurrent();
      sleep.startAtEndOfEpisode();
      await complete();
      expect(played(), ['Current']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
      expect(player.pauseCalls, 1);
      expect(sleep.state, const SleepTimerOff());
    });

    test('the episode after a stop advances normally again', () async {
      await playCurrent();
      sleep.startAtEndOfEpisode();
      await complete();
      expect(played(), ['Current']);
      await player.play(alpha, current);
      await pumpEventQueue();
      await complete();
      expect(played(), ['Current', 'Current', 'Q1']);
    });

    test('a countdown does not prevent advancing', () async {
      await playCurrent();
      sleep.start(const Duration(hours: 1));
      await complete();
      expect(played(), ['Current', 'Q1']);
      sleep.cancel();
    });
  });

  group('playNext', () {
    test('plays the first queued episode now and removes it', () async {
      await playCurrent();
      expect(await advancer.playNext(), isTrue);
      expect(played(), ['Current', 'Q1']);
      expect(queued(), ['Q2', 'Q3']);
    });

    test('works when nothing is playing', () async {
      expect(await advancer.playNext(), isTrue);
      expect(played(), ['Q1']);
    });

    test('an empty queue does nothing', () async {
      queue = FakeQueueRepository();
      await rebuild();
      await playCurrent();
      expect(await advancer.playNext(), isFalse);
      expect(played(), ['Current']);
    });

    test('does not put the interrupted episode back', () async {
      await playCurrent();
      await advancer.playNext();
      expect(queued(), ['Q2', 'Q3']);
    });

    test('works with autoplay off', () async {
      await settings.setAutoplayQueue(false);
      await playCurrent();
      expect(await advancer.playNext(), isTrue);
      expect(played(), ['Current', 'Q1']);
    });
  });

  group('playFrom', () {
    test(
      'saves the position, then plays; a queued episode leaves the queue',
      () async {
        var savedWhenPlayed = -1;
        final sub = player.states.listen(
          (_) => savedWhenPlayed = states.savePositionCalls.length,
        );
        await advancer.playFrom(bravo, q2, const Duration(seconds: 90));
        await sub.cancel();
        expect(savedWhenPlayed, 1);
        expect(states.savePositionCalls.single, (
          bravo.feedUrl,
          'Q2',
          const Duration(seconds: 90),
        ));
        expect(played(), ['Q2']);
        expect(queued(), ['Q1', 'Q3']);
      },
    );

    test(
      'a played episode is marked unplayed first, so it starts there',
      () async {
        await states.markPlayed(bravo.feedUrl, 'Other');
        await advancer.playFrom(bravo, other, const Duration(minutes: 5));
        final state = await states.get(bravo.feedUrl, 'Other');
        expect(state.played, isFalse);
        expect(state.position, const Duration(minutes: 5));
        expect(played(), ['Other']);
      },
    );

    test('plays from the start when the state cannot be written', () async {
      states.error = StateError('db');
      await advancer.playFrom(bravo, other, const Duration(minutes: 5));
      expect(played(), ['Other']);
    });
  });

  group('playNow', () {
    test('a queued episode plays and leaves the queue', () async {
      await playCurrent();
      await advancer.playNow(bravo, q2);
      expect(played(), ['Current', 'Q2']);
      expect(queued(), ['Q1', 'Q3']);
    });

    test('another episode plays without touching the queue', () async {
      await playCurrent();
      await advancer.playNow(bravo, other);
      expect(played(), ['Current', 'Other']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
      expect(queue.writes, isEmpty);
    });

    test('the interrupted episode is not queued', () async {
      await playCurrent();
      await advancer.playNow(bravo, other);
      expect(queued(), isNot(contains('Current')));
    });

    test('plays even when the queue cannot be written', () async {
      queue.error = StateError('db');
      await advancer.playNow(bravo, q2);
      expect(played(), ['Q2']);
    });

    test('the removal finishes before playback starts', () async {
      final gate = Completer<void>();
      queue.gate = gate.future;
      final done = advancer.playNow(bravo, q2);
      await pumpEventQueue();
      expect(played(), isEmpty);
      gate.complete();
      await done;
      expect(played(), ['Q2']);
      expect(queued(), ['Q1', 'Q3']);
    });
  });

  group('a dequeue that is overtaken', () {
    test('cannot replace a newer load; the episode goes back first', () async {
      await playCurrent();
      final gate = Completer<void>();
      queue.gate = gate.future;
      final pending = advancer.playNext();
      await pumpEventQueue();
      // The user starts something else while the dequeue is pending.
      queue.gate = null;
      await player.play(bravo, other);
      gate.complete();
      expect(await pending, isFalse);
      expect(played(), ['Current', 'Other']);
      expect(player.state.episode!.guid, 'Other');
      expect(queued(), ['Q1', 'Q2', 'Q3']);
    });

    test('an auto-advance overtaken the same way plays nothing', () async {
      await playCurrent();
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect(played(), ['Current', 'Q1']);
    });

    test('nothing plays after dispose while a dequeue is pending', () async {
      await playCurrent();
      final gate = Completer<void>();
      queue.gate = gate.future;
      final pending = advancer.playNext();
      await pumpEventQueue();
      await advancer.dispose();
      queue.gate = null;
      gate.complete();
      expect(await pending, isFalse);
      expect(played(), ['Current']);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
    });

    test('a failing put-back does not throw', () async {
      await playCurrent();
      final gate = Completer<void>();
      queue.gate = gate.future;
      final pending = advancer.playNext();
      await pumpEventQueue();
      queue.gate = null;
      await player.play(bravo, other);
      queue.playNextError = StateError('db');
      gate.complete();
      expect(await pending, isFalse);
      expect(player.state.episode!.guid, 'Other');
    });
  });

  group('queuing the current episode (S3)', () {
    test('queueNext and queueLast ignore the episode that plays', () async {
      await playCurrent();
      expect(await advancer.queueNext(alpha, current), isFalse);
      expect(await advancer.queueLast(alpha, current), isFalse);
      expect(queued(), ['Q1', 'Q2', 'Q3']);
      expect(queue.writes, isEmpty);
    });

    test('the same guid in another podcast is another episode', () async {
      await playCurrent();
      final twin = podcastOf('Twin');
      expect(await advancer.queueLast(twin, current), isTrue);
      expect(queued().last, 'Current');
    });

    test(
      'a differently written feed URL is still the current episode',
      () async {
        await playCurrent();
        final loud = Podcast(
          feedUrl: Uri.parse('HTTPS://EXAMPLE.com:443/alpha.xml'),
          title: 'Alpha',
        );
        expect(await advancer.queueNext(loud, current), isFalse);
        expect(queue.writes, isEmpty);
      },
    );

    test('other episodes are queued first or last', () async {
      await playCurrent();
      expect(await advancer.queueNext(bravo, other), isTrue);
      expect(await advancer.queueLast(alpha, episodeOf('Last')), isTrue);
      expect(queued(), ['Other', 'Q1', 'Q2', 'Q3', 'Last']);
    });

    test('with nothing playing anything can be queued', () async {
      expect(await advancer.queueLast(alpha, current), isTrue);
      expect(queued().last, 'Current');
    });
  });

  group('hasNext', () {
    test('follows the queue', () async {
      final seen = <bool>[];
      final sub = advancer.hasNextChanges.listen(seen.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(advancer.hasNext, isTrue);
      await queue.clear();
      await pumpEventQueue();
      expect(advancer.hasNext, isFalse);
      await queue.addLast(alpha, q1);
      await pumpEventQueue();
      expect(advancer.hasNext, isTrue);
      expect(seen, [false, true]);
    });

    test('is false before the queue is known and for an empty queue', () async {
      queue = FakeQueueRepository();
      await rebuild();
      expect(advancer.hasNext, isFalse);
      await pumpEventQueue();
      expect(advancer.hasNext, isFalse);
    });
  });

  test('PlaybackState of the played episode keeps the podcast', () async {
    await advancer.playNow(bravo, q2);
    final PlaybackState state = player.state;
    expect(state.podcast!.title, 'Bravo');
    expect(state.episode, isA<Episode>());
  });

  group('continue with the podcast (D9)', () {
    DateTime day(int d) => DateTime.utc(2026, 1, d);

    /// Feed order is newest first, as feeds are written.
    Podcast show(List<Episode> feedOrder) =>
        podcastOf('Show', episodes: feedOrder);

    Future<Podcast> subscribed(List<Episode> feedOrder) async {
      final p = show(feedOrder);
      podcasts = FakePodcastRepository([p]);
      queue = FakeQueueRepository();
      await rebuild();
      return p;
    }

    Future<void> finish(Podcast p, Episode e) async {
      await player.play(p, e);
      await pumpEventQueue();
      await complete();
    }

    Episode dated(String guid, int d) => episodeOf(guid, publishedAt: day(d));

    test('plays the next newer episode when the queue is empty', () async {
      final p = await subscribed([
        dated('e3', 3),
        dated('e2', 2),
        dated('e1', 1),
      ]);
      await finish(p, dated('e1', 1));
      expect(played(), ['e1', 'e2']);
      expect(player.state.playing, isTrue);
      expect(player.playCalls.last.$1.title, 'Show');
      expect(queue.writes, isEmpty);
    });

    test('orders by publishedAt, not by feed position', () async {
      final p = await subscribed([dated('b', 5), dated('a', 9), dated('c', 1)]);
      await finish(p, dated('c', 1));
      await complete();
      await complete();
      expect(played(), ['c', 'b', 'a']);
    });

    test('keeps going to the newest, then stops', () async {
      final p = await subscribed([
        dated('e3', 3),
        dated('e2', 2),
        dated('e1', 1),
      ]);
      await finish(p, dated('e1', 1));
      await complete();
      await complete();
      await complete();
      expect(played(), ['e1', 'e2', 'e3']);
      expect(player.state.playing, isFalse);
    });

    test(
      'after a queue of one non-newest episode, its next one plays',
      () async {
        final p = await subscribed([
          dated('e3', 3),
          dated('e2', 2),
          dated('e1', 1),
        ]);
        queue = FakeQueueRepository([(p, dated('e2', 2))]);
        await rebuild();
        await player.play(p, dated('e1', 1));
        await pumpEventQueue();
        await complete();
        await complete();
        expect(played(), ['e1', 'e2', 'e3']);
      },
    );

    test('after a queue of the newest episode, playback stops', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      queue = FakeQueueRepository([(p, dated('e2', 2))]);
      await rebuild();
      await player.play(p, dated('e1', 1));
      await pumpEventQueue();
      await complete();
      await complete();
      expect(played(), ['e1', 'e2']);
      expect(player.state.playing, isFalse);
    });

    test('skips played episodes', () async {
      final p = await subscribed([
        dated('e4', 4),
        dated('e3', 3),
        dated('e2', 2),
        dated('e1', 1),
      ]);
      states.seed(p.feedUrl, 'e2', EpisodeState(played: true));
      states.seed(p.feedUrl, 'e3', EpisodeState(played: true));
      await finish(p, dated('e1', 1));
      expect(played(), ['e1', 'e4']);
    });

    test('archived episodes are skipped (S24)', () async {
      final p = await subscribed([
        dated('e4', 4),
        dated('e3', 3),
        dated('e2', 2),
        dated('e1', 1),
      ]);
      states.seed(p.feedUrl, 'e2', EpisodeState(archived: true));
      states.seed(p.feedUrl, 'e3', EpisodeState(played: true));
      await finish(p, dated('e1', 1));
      expect(played(), ['e1', 'e4']);
    });

    test('stops when every later episode is archived', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      states.seed(p.feedUrl, 'e2', EpisodeState(archived: true));
      await finish(p, dated('e1', 1));
      expect(played(), ['e1']);
    });

    test('an archived episode that was started is still skipped', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      states.seed(
        p.feedUrl,
        'e2',
        EpisodeState(position: Duration(minutes: 5), archived: true),
      );
      await finish(p, dated('e1', 1));
      expect(played(), ['e1']);
    });

    test('stops when every later episode is played', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      states.seed(p.feedUrl, 'e2', EpisodeState(played: true));
      await finish(p, dated('e1', 1));
      expect(played(), ['e1']);
    });

    test('an in-progress episode counts as unplayed', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      states.seed(
        p.feedUrl,
        'e2',
        EpisodeState(position: Duration(minutes: 5)),
      );
      await finish(p, dated('e1', 1));
      expect(played(), ['e1', 'e2']);
    });

    test('older unplayed episodes are not visited', () async {
      final p = await subscribed([
        dated('e3', 3),
        dated('e2', 2),
        dated('e1', 1),
      ]);
      await finish(p, dated('e2', 2));
      expect(played(), ['e2', 'e3']);
    });

    test('the newest episode finishing stops', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      await finish(p, dated('e2', 2));
      expect(played(), ['e2']);
      expect(player.state.playing, isFalse);
    });

    test('undated episodes come first, in reverse feed order', () async {
      final p = await subscribed([
        episodeOf('u1'),
        dated('d1', 1),
        episodeOf('u2'),
        episodeOf('u3'),
      ]);
      await finish(p, episodeOf('u3'));
      await complete();
      await complete();
      await complete();
      expect(played(), ['u3', 'u2', 'u1', 'd1']);
    });

    test('equal dates follow feed position, last of the feed first', () async {
      final p = await subscribed([dated('x', 1), dated('y', 1), dated('z', 1)]);
      await finish(p, dated('z', 1));
      await complete();
      expect(played(), ['z', 'y', 'x']);
    });

    test('the queue goes first, and continuing resumes afterwards', () async {
      final p = show([dated('e2', 2), dated('e1', 1)]);
      podcasts = FakePodcastRepository([p]);
      queue = FakeQueueRepository([(alpha, q1)]);
      await rebuild();
      await finish(p, dated('e1', 1));
      expect(played(), ['e1', 'Q1']);
      expect(queued(), isEmpty);
      await complete();
      expect(played(), ['e1', 'Q1']);
    });

    test('the setting off: nothing continues', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      await settings.setContinueWithPodcast(false);
      await finish(p, dated('e1', 1));
      expect(played(), ['e1']);
    });

    test('the setting is read at each completion', () async {
      final p = await subscribed([
        dated('e3', 3),
        dated('e2', 2),
        dated('e1', 1),
      ]);
      await settings.setContinueWithPodcast(false);
      await finish(p, dated('e1', 1));
      await settings.setContinueWithPodcast(true);
      await finish(p, dated('e1', 1));
      expect(played(), ['e1', 'e1', 'e2']);
    });

    test('autoplay off: nothing continues, even with the setting on', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      await settings.setAutoplayQueue(false);
      await finish(p, dated('e1', 1));
      expect(played(), ['e1']);
    });

    test('the end-of-episode sleep timer stops it', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      await player.play(p, dated('e1', 1));
      await pumpEventQueue();
      sleep.startAtEndOfEpisode();
      await complete();
      expect(played(), ['e1']);
    });

    test('an unsubscribed podcast does not continue', () async {
      final p = show([dated('e2', 2), dated('e1', 1)]);
      await subscribed([dated('e2', 2), dated('e1', 1)]);
      await podcasts.unsubscribe(p.feedUrl);
      await finish(p, dated('e1', 1));
      expect(played(), ['e1']);
    });

    test('a finished episode no longer in the feed stops', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      await finish(p, dated('gone', 0));
      expect(played(), ['gone']);
    });

    test('another episode loading meanwhile is not replaced', () async {
      final p = await subscribed([dated('e2', 2), dated('e1', 1)]);
      await player.play(p, dated('e1', 1));
      await pumpEventQueue();
      final loadId = player.state.loadId;
      player.emit(player.state.copyWith(playing: false, completed: true));
      await player.play(alpha, other);
      await pumpEventQueue();
      expect(player.state.loadId, isNot(loadId));
      expect(played(), ['e1', 'Other']);
    });
  });
}
