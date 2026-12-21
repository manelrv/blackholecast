import 'dart:async';

import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';

final feed = Uri.parse('https://x.test/f');
final podcast = Podcast(feedUrl: feed, title: 'P');

Episode episode(String id) => Episode(
  guid: id,
  title: id,
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
);

void main() {
  late FakeEpisodePlayer player;
  late FakeEpisodeStateRepository states;
  late ListeningProgressTracker tracker;
  final a = episode('A');
  final b = episode('B');

  Duration s(int seconds) => Duration(seconds: seconds);

  Future<void> moveTo(Duration position) async {
    player.emit(player.state.copyWith(position: position));
    await pumpEventQueue();
  }

  Future<void> start(Episode e, [Duration at = Duration.zero]) async {
    await player.play(podcast, e);
    if (at > Duration.zero) {
      // As the real player: the start position arrives while loading.
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: e,
          playing: true,
          loading: true,
          position: at,
        ),
      );
      player.emit(player.state.copyWith(loading: false));
    }
    await pumpEventQueue();
  }

  setUp(() {
    player = FakeEpisodePlayer();
    states = FakeEpisodeStateRepository();
    tracker = ListeningProgressTracker(player, states);
  });
  tearDown(() => tracker.dispose());

  test('starting an episode saves nothing', () async {
    await start(a, s(100));
    expect(states.savePositionCalls, isEmpty);
    expect(states.markPlayedCalls, isEmpty);
  });

  test('no save before 5 s of playback, a save once 5 s passed', () async {
    await start(a, s(10));
    await moveTo(s(11));
    await moveTo(s(14));
    expect(states.savePositionCalls, isEmpty);

    await moveTo(s(15));
    expect(states.savePositionCalls, [(feed, 'A', s(15))]);

    await moveTo(s(19));
    expect(states.savePositionCalls, hasLength(1));
    await moveTo(s(20));
    expect(states.savePositionCalls.last, (feed, 'A', s(20)));
    expect(states.savePositionCalls, hasLength(2));
  });

  test('pause saves the current position', () async {
    await start(a);
    await moveTo(s(3));
    await player.pause();
    await pumpEventQueue();
    expect(states.savePositionCalls, [(feed, 'A', s(3))]);
  });

  test('seek saves the new position, playing or paused', () async {
    await start(a);
    await player.seek(s(42));
    await pumpEventQueue();
    expect(states.savePositionCalls, [(feed, 'A', s(42))]);

    await player.pause();
    await pumpEventQueue();
    await player.seek(s(50));
    await pumpEventQueue();
    expect(states.savePositionCalls.last, (feed, 'A', s(50)));
  });

  test(
    'an accidental next keeps the position and marks nothing played',
    () async {
      final advancer = QueueAdvancer(
        player: player,
        queue: FakeQueueRepository([(podcast, b)]),
        settings: FakePlaybackSettingsRepository(),
        sleepTimer: SleepTimer(player, flush: () async {}),
        podcasts: FakePodcastRepository.new,
        states: () => states,
      );
      addTearDown(advancer.dispose);
      await start(a);
      await moveTo(s(120));
      expect(await advancer.playNext(), isTrue);
      await pumpEventQueue();
      expect(player.state.episode!.guid, 'B');
      expect(states.savePositionCalls.map((c) => c.$3).toSet(), {s(120)});
      expect(states.markPlayedCalls, isEmpty);
      expect(
        await states.get(feed, 'A'),
        const EpisodeState(position: Duration(seconds: 120)),
      );
    },
  );

  test('switching saves the last position of the previous episode', () async {
    await start(a);
    await moveTo(s(3));
    await start(b);
    expect(states.savePositionCalls, [(feed, 'A', s(3))]);
    expect(await states.get(feed, 'B'), const EpisodeState());
  });

  test(
    'an episode still loading never overwrites the saved position',
    () async {
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: a,
          playing: true,
          loading: true,
        ),
      );
      await pumpEventQueue();
      await start(b);
      expect(states.savePositionCalls, isEmpty);
    },
  );

  test('completing marks played and no later save overwrites it', () async {
    await start(a, s(100));
    player.emit(player.state.copyWith(playing: false, completed: true));
    await pumpEventQueue();
    expect(states.markPlayedCalls, [(feed, 'A')]);

    await moveTo(s(200));
    await player.seek(s(10));
    await pumpEventQueue();
    await start(b);
    expect(states.savePositionCalls, isEmpty);
    expect(states.markPlayedCalls, hasLength(1));
    expect((await states.get(feed, 'A')).played, isTrue);
  });

  test('playing the episode again after completion tracks it again', () async {
    await start(a);
    player.emit(player.state.copyWith(playing: false, completed: true));
    await pumpEventQueue();
    await start(a);
    await moveTo(s(7));
    await player.pause();
    await pumpEventQueue();
    expect(states.savePositionCalls, [(feed, 'A', s(7))]);
  });

  test(
    'reloading the same episode then switching saves nothing for it',
    () async {
      await start(a, s(93));
      await moveTo(s(93));
      await player.play(podcast, a);
      player.emit(
        player.state.copyWith(loading: true, position: Duration.zero),
      );
      await pumpEventQueue();
      await start(b);
      expect(states.savePositionCalls, isEmpty);
      expect(states.markPlayedCalls, isEmpty);
    },
  );

  group('flush', () {
    test('saves the current position now, below the 5 s interval', () async {
      await start(a);
      await moveTo(s(3));
      expect(states.savePositionCalls, isEmpty);
      await tracker.flush();
      expect(states.savePositionCalls, [(feed, 'A', s(3))]);
    });

    test('does not repeat a position that is already saved', () async {
      await start(a);
      await moveTo(s(3));
      await player.pause();
      await pumpEventQueue();
      await tracker.flush();
      expect(states.savePositionCalls, [(feed, 'A', s(3))]);
    });

    test('saves nothing when nothing is loaded', () async {
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
    });

    test('never saves an episode that is still loading', () async {
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: a,
          playing: true,
          loading: true,
          position: s(40),
        ),
      );
      await pumpEventQueue();
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
    });

    test('never saves a reloading episode (superseded load)', () async {
      await start(a, s(93));
      await moveTo(s(94));
      await player.play(podcast, a);
      player.emit(
        player.state.copyWith(loading: true, position: Duration.zero),
      );
      await pumpEventQueue();
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
    });

    test('never overwrites a completed episode', () async {
      await start(a, s(100));
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      await moveTo(s(200));
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
      expect(states.markPlayedCalls, [(feed, 'A')]);
      expect((await states.get(feed, 'A')).played, isTrue);
    });

    test('completes after the write is stored', () async {
      await start(a);
      await moveTo(s(2));
      await tracker.flush();
      expect((await states.get(feed, 'A')).position, s(2));
    });

    test('rejects a new load before its stream event arrives', () async {
      await start(a);
      await moveTo(s(3));
      // Same episode, new load: the tracker has not seen the event yet.
      unawaited(player.play(podcast, a));
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
    });

    test('rejects another episode before its stream event arrives', () async {
      await start(a);
      await moveTo(s(3));
      unawaited(player.play(podcast, b));
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
    });

    test('concurrent flushes save the position once', () async {
      await start(a);
      await moveTo(s(3));
      await Future.wait([tracker.flush(), tracker.flush()]);
      expect(states.savePositionCalls, [(feed, 'A', s(3))]);
    });

    test('after dispose it does nothing', () async {
      await start(a);
      await moveTo(s(3));
      await tracker.dispose();
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
    });
  });

  test('dispose stops listening', () async {
    await tracker.dispose();
    await start(a);
    await player.pause();
    await pumpEventQueue();
    expect(states.savePositionCalls, isEmpty);
  });
}
