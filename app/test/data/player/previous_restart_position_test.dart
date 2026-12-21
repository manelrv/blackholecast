import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';

/// A "Previous" that restarts the item must not lose its saved position until
/// the user really listens from the start (previous-episode S4, maintainer's
/// walk-through): the tracker holds the pre-restart position for the first
/// [previousRestartThreshold] of playback after the restart.
final feed = Uri.parse('https://x.test/f');
final podcast = Podcast(feedUrl: feed, title: 'P');

Episode episode(String id) => Episode(
  guid: id,
  title: id,
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
);

Duration s(int seconds) => Duration(seconds: seconds);
Duration m(int minutes) => Duration(minutes: minutes);

void main() {
  late FakeEpisodePlayer player;
  late FakeEpisodeStateRepository states;
  late FakeQueueRepository queue;
  late ListeningProgressTracker tracker;
  late SleepTimer sleep;
  late QueueAdvancer advancer;
  final z = episode('Z');
  final a = episode('A');
  final b = episode('B');
  final q = episode('Q');

  Future<void> at(Duration position) async {
    player.emit(player.state.copyWith(position: position));
    await pumpEventQueue();
  }

  Future<void> start(Episode e) async {
    await advancer.playNow(podcast, e);
    await pumpEventQueue();
  }

  Future<Duration> saved(Episode e) async =>
      (await states.get(feed, e.guid)).position;

  /// Z listened to for a while, then A listened to up to 30:00.
  Future<void> listenZthenAat30() async {
    await start(z);
    await at(s(300));
    await start(a);
    await at(m(30));
  }

  setUp(() {
    player = FakeEpisodePlayer();
    states = FakeEpisodeStateRepository();
    queue = FakeQueueRepository([(podcast, q)]);
    tracker = ListeningProgressTracker(player, states);
    sleep = SleepTimer(player, flush: () async {});
    advancer = QueueAdvancer(
      player: player,
      queue: queue,
      settings: FakePlaybackSettingsRepository(),
      sleepTimer: sleep,
      podcasts: FakePodcastRepository.new,
      states: () => states,
      holdPosition: tracker.holdPosition,
    );
  });
  tearDown(() async {
    await advancer.dispose();
    await sleep.dispose();
    await tracker.dispose();
  });

  group('restart then leave within 30 s', () {
    test('Previous again: the item keeps 30:00 and heads Up Next', () async {
      await listenZthenAat30();
      await advancer.previous(); // restart A
      await at(Duration.zero);
      await at(s(10));
      await advancer.previous(); // under 30 s: back to Z
      await pumpEventQueue();
      expect(player.state.episode!.guid, 'Z');
      expect(await saved(z), s(300));
      expect(await saved(a), m(30));
      expect(queue.current.first.episode.guid, 'A');
    });

    test('Next keeps the position too', () async {
      await listenZthenAat30();
      await advancer.previous();
      await at(s(10));
      expect(await advancer.playNext(), isTrue);
      await pumpEventQueue();
      expect(player.state.episode!.guid, 'Q');
      expect(await saved(a), m(30));
      expect(states.markPlayedCalls, isEmpty);
    });

    test('picking another item keeps it', () async {
      await listenZthenAat30();
      await advancer.previous();
      await at(s(10));
      await start(b);
      expect(await saved(a), m(30));
    });

    test('pausing and flushing while held save nothing', () async {
      await listenZthenAat30();
      await advancer.previous();
      await at(s(10));
      await player.pause();
      await pumpEventQueue();
      await tracker.flush();
      expect(await saved(a), m(30));
    });

    test(
      'the exact pre-restart position is stored, not the last tick',
      () async {
        await start(a);
        await at(m(30)); // saved
        await at(m(30) + s(3)); // under the save interval: not saved
        await advancer.previous();
        await at(s(5));
        await start(b);
        expect(await saved(a), m(30) + s(3));
      },
    );
  });

  group('restart then keep listening', () {
    test('30 s of playback from the restart replace the position', () async {
      await listenZthenAat30();
      await advancer.previous();
      await at(Duration.zero);
      await at(s(29));
      expect(await saved(a), m(30));
      await at(s(31));
      expect(await saved(a), s(31));
      await at(s(40));
      await start(b);
      expect(await saved(a), s(40));
    });

    test('a seek of the user ends the hold', () async {
      await listenZthenAat30();
      await advancer.previous();
      await at(s(10));
      await player.seek(s(120));
      await pumpEventQueue();
      expect(await saved(a), s(120));
    });

    test('loading the item again starts without a hold', () async {
      await listenZthenAat30();
      await advancer.previous();
      await at(s(10));
      await start(b);
      await start(a); // a new load of A
      await at(s(8));
      await player.pause();
      await pumpEventQueue();
      expect(await saved(a), s(8));
    });
  });

  group('no hold', () {
    test('a restart under 30 s never happens, so nothing is held', () async {
      await start(z);
      await at(s(300));
      await start(a);
      await at(s(10));
      await advancer.previous(); // goes back to Z
      await pumpEventQueue();
      expect(await saved(a), s(10));
    });
  });
}
