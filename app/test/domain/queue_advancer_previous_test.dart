import 'dart:async';

import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_history_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

/// "Previous like a music player" (previous-episode S2 to S4): the one
/// implementation, `QueueAdvancer.previous`, that every previous control uses.
final alpha = podcastOf('Alpha');
final bravo = podcastOf('Bravo');
final a = episodeOf('A');
final b = episodeOf('B');
final c = episodeOf('C');
final q1 = episodeOf('Q1');
final q2 = episodeOf('Q2');
final station = RadioStation(
  id: 'radio-1',
  name: 'Radio 1',
  streamUrl: 'https://live.test/1',
);

Duration s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  late FakeEpisodePlayer player;
  late FakeQueueRepository queue;
  late FakeHistoryRepository history;
  late SleepTimer sleep;
  late QueueAdvancer advancer;

  final held = <(Uri, String, Duration)>[];

  QueueAdvancer build({bool withHistory = true}) => QueueAdvancer(
    player: player,
    queue: queue,
    settings: FakePlaybackSettingsRepository(),
    sleepTimer: sleep,
    podcasts: FakePodcastRepository.new,
    states: FakeEpisodeStateRepository.new,
    history: withHistory ? () => history : null,
    holdPosition: (feed, guid, position) => held.add((feed, guid, position)),
  );

  setUp(() {
    held.clear();
    player = FakeEpisodePlayer();
    queue = FakeQueueRepository([(alpha, q1), (bravo, q2)]);
    history = FakeHistoryRepository();
    sleep = SleepTimer(player, flush: () async {});
    advancer = build();
  });
  tearDown(() async {
    await advancer.dispose();
    await sleep.dispose();
  });

  Future<void> at(num seconds) async {
    player.emit(player.state.copyWith(position: s(seconds)));
    await pumpEventQueue();
  }

  Future<void> playNow(Podcast p, Episode e) async {
    await advancer.playNow(p, e);
    await pumpEventQueue();
  }

  List<String> queued() => [for (final e in queue.current) e.episode.guid];
  List<String> played() => [for (final (_, e) in player.playCalls) e.guid];

  group('restart (30 s or more into the item)', () {
    test('restarts and touches neither the queue nor the player', () async {
      await playNow(alpha, a);
      await advancer.playNext(); // Q1 plays, A is behind
      await pumpEventQueue();
      await at(60);
      await advancer.previous();
      expect(player.seekCalls, [Duration.zero]);
      expect(played(), ['A', 'Q1']);
      expect(queued(), ['Q2']);
    });

    test('asks to hold the position before the restart seek', () async {
      await playNow(alpha, a);
      await at(60);
      await advancer.previous();
      expect(held, [(alpha.feedUrl, 'A', s(60))]);
      expect(player.seekCalls, [Duration.zero]);
    });

    test('a step back and a restart under 30 s hold nothing', () async {
      await playNow(alpha, a);
      await playNow(alpha, b);
      await at(10);
      await advancer.previous();
      await pumpEventQueue();
      await advancer.previous(); // nothing earlier: restart
      expect(held, isEmpty);
    });

    test('the threshold is a named constant of 30 s, inclusive', () async {
      expect(previousRestartThreshold, const Duration(seconds: 30));
      await playNow(alpha, a);
      await playNow(alpha, b);
      await at(30);
      await advancer.previous();
      expect(player.seekCalls, [Duration.zero]);
      expect(played(), ['A', 'B']);
    });
  });

  group('go back (under 30 s into the item)', () {
    test('plays the item played before and queues the current first', () async {
      await playNow(alpha, a);
      await at(120);
      await advancer.playNext(); // accidental Next: Q1 plays
      await pumpEventQueue();
      await at(29.9);
      await advancer.previous();
      await pumpEventQueue();
      expect(played(), ['A', 'Q1', 'A']);
      expect(player.playCalls.last.$1.title, 'Alpha');
      expect(player.seekCalls, isEmpty);
      expect(queued(), ['Q1', 'Q2']);
    });

    test('a user pick and an auto-advance are steps back too', () async {
      await playNow(alpha, a);
      await playNow(bravo, b);
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue(); // auto-advance: Q1 plays after B finished
      expect(played(), ['A', 'B', 'Q1']);
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'B');
      expect(player.playCalls.last.$1.title, 'Bravo');
      expect(queued(), ['Q1', 'Q2']);
    });

    test('a finished previous item is still returned to', () async {
      await playNow(alpha, a);
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue(); // A finished, Q1 auto-advanced
      await advancer.previous();
      await pumpEventQueue();
      expect(played(), ['A', 'Q1', 'A']);
      expect(queued(), ['Q1', 'Q2']);
    });

    test('the previous item leaves the queue if it was queued', () async {
      await playNow(alpha, a);
      await playNow(alpha, b);
      await advancer.queueLast(alpha, a);
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'A');
      expect(queued(), ['B', 'Q1', 'Q2']);
    });

    test('the same episode loaded again is not a step back', () async {
      await playNow(alpha, a);
      await playNow(alpha, a); // reload of the same item
      await playNow(alpha, b);
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'A');
      await advancer.previous(); // nothing earlier: restart
      expect(player.seekCalls, [Duration.zero]);
    });

    test('a failing queue still goes back', () async {
      await playNow(alpha, a);
      await playNow(alpha, b);
      queue.error = StateError('db');
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'A');
    });
  });

  group('radio', () {
    test('goes back to the station that played before', () async {
      await player.playStation(station);
      await pumpEventQueue();
      await playNow(alpha, a);
      await advancer.previous();
      await pumpEventQueue();
      expect(player.stationCalls, [station, station]);
      expect(player.state.station, station);
      expect(queued(), ['A', 'Q1', 'Q2']);
    });

    test('a station is not an item to step back from', () async {
      await playNow(alpha, a);
      await player.playStation(station);
      await pumpEventQueue();
      await advancer.previous();
      expect(player.seekCalls, isEmpty);
      expect(played(), ['A']);
      expect(player.stationCalls, [station]);
      expect(queued(), ['Q1', 'Q2']);
    });
  });

  group('nothing before', () {
    test('restarts when nothing played before', () async {
      await playNow(alpha, a);
      await advancer.previous();
      expect(player.seekCalls, [Duration.zero]);
      expect(played(), ['A']);
      expect(queued(), ['Q1', 'Q2']);
    });

    test('does nothing with nothing loaded', () async {
      await advancer.previous();
      expect(player.seekCalls, isEmpty);
      expect(player.playCalls, isEmpty);
    });
  });

  group('repeated previous', () {
    test('walks back one step at a time, then restarts', () async {
      await playNow(alpha, a);
      await playNow(alpha, b);
      await playNow(alpha, c);
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'B');
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'A');
      expect(queued(), ['B', 'C', 'Q1', 'Q2']);
      await advancer.previous();
      expect(player.seekCalls, [Duration.zero]);
      expect(played(), ['A', 'B', 'C', 'B', 'A']);
    });

    test('two presses at once make one step', () async {
      await playNow(alpha, a);
      await playNow(alpha, b);
      await playNow(alpha, c);
      final gate = Completer<void>();
      queue.gate = gate.future;
      final first = advancer.previous();
      final second = advancer.previous();
      gate.complete();
      await Future.wait([first, second]);
      await pumpEventQueue();
      expect(played(), ['A', 'B', 'C', 'B']);
    });
  });

  group('cold start: the persisted history', () {
    test('goes back to the last other entry, once', () async {
      await history.record(bravo, b);
      await history.record(alpha, a);
      await history.record(alpha, c); // the current one listened before
      await playNow(alpha, c);
      await advancer.previous();
      await pumpEventQueue();
      expect(played(), ['C', 'A']);
      expect(player.playCalls.last.$1.title, 'Alpha');
      expect(queued(), ['C', 'Q1', 'Q2']);
      // No ping-pong between two history entries: the next one restarts.
      await advancer.previous();
      expect(player.seekCalls, [Duration.zero]);
      expect(played(), ['C', 'A']);
    });

    test('is not used once the session has a stack', () async {
      await history.record(bravo, b);
      await playNow(alpha, a);
      await playNow(alpha, c);
      await advancer.previous();
      await pumpEventQueue();
      expect(played().last, 'A');
      await advancer.previous(); // stack empty: restart, not history
      expect(player.seekCalls, [Duration.zero]);
    });

    test('only the current episode in history restarts', () async {
      await history.record(alpha, a);
      await playNow(alpha, a);
      await advancer.previous();
      expect(player.seekCalls, [Duration.zero]);
      expect(played(), ['A']);
    });

    test('an unreadable history restarts', () async {
      await playNow(alpha, a);
      final broken = QueueAdvancer(
        player: player,
        queue: queue,
        settings: FakePlaybackSettingsRepository(),
        sleepTimer: sleep,
        podcasts: FakePodcastRepository.new,
        states: FakeEpisodeStateRepository.new,
        history: () => throw StateError('no history'),
      );
      addTearDown(broken.dispose);
      await broken.previous();
      expect(player.seekCalls, [Duration.zero]);
    });
  });
}
