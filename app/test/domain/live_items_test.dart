import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/listening_history_recorder.dart';
import 'package:blackholecast/domain/listening_stats_accumulator.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_bookmark_repository.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_history_repository.dart';
import '../support/fake_listening_stats_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

/// A station is a live item (D52): nothing is saved, recorded, counted,
/// bookmarked or advanced for it, and the same code still does all of that for
/// the episodes before and after it.
void main() {
  const station = RadioStation(
    id: 'uuid-1',
    name: 'Radio Uno',
    streamUrl: 'https://live.test/uno',
  );
  final podcast = podcastOf('Show');
  final a = episodeOf('A');
  final b = episodeOf('B');

  Duration s(int seconds) => Duration(seconds: seconds);

  late FakeEpisodePlayer player;

  /// The player reports [position] and, with [loading] false, that it plays:
  /// for a station this is what a real engine event stream would be if the
  /// position were not ignored by the core.
  Future<void> moveTo(Duration position, {bool loading = false}) async {
    player.emit(player.state.copyWith(position: position, loading: loading));
    await pumpEventQueue();
  }

  /// An episode playing: its state as the player reports it.
  Future<void> startEpisode(Episode e, [Duration at = Duration.zero]) async {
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
          loadId: player.state.loadId,
        ),
      );
      player.emit(player.state.copyWith(loading: false));
    }
    await pumpEventQueue();
  }

  setUp(() => player = FakeEpisodePlayer());

  group('RadioStation and the live item', () {
    test('the item carries the name and the logo, nothing else', () {
      const withLogo = RadioStation(
        id: 'curated:es-rac1',
        name: 'RAC1',
        streamUrl: 'https://live.test/rac1',
        favicon: 'https://live.test/rac1.png',
        hls: true,
        curated: true,
      );
      final (p, e) = liveItemOf(withLogo);
      expect(p.title, 'RAC1');
      expect(p.imageUrl, Uri.parse('https://live.test/rac1.png'));
      expect(p.feedUrl.scheme, 'radio');
      expect(e.guid, 'curated:es-rac1');
      expect(e.title, 'RAC1');
      expect(e.duration, isNull);
      expect(e.imageUrl, Uri.parse('https://live.test/rac1.png'));
    });

    test('a favicon that is not an absolute URL is no artwork', () {
      const broken = RadioStation(
        id: 'x',
        name: 'X',
        streamUrl: 'https://live.test/x',
        favicon: 'not a url',
      );
      expect(liveItemOf(broken).$2.imageUrl, isNull);
      const none = RadioStation(
        id: 'x',
        name: 'X',
        streamUrl: 'https://live.test/x',
      );
      expect(liveItemOf(none).$2.imageUrl, isNull);
    });

    test('stations compare by every field', () {
      const one = RadioStation(
        id: 'a',
        name: 'A',
        streamUrl: 'https://s.test/a',
        languages: ['es'],
        tags: ['news'],
      );
      const same = RadioStation(
        id: 'a',
        name: 'A',
        streamUrl: 'https://s.test/a',
        languages: ['es'],
        tags: ['news'],
      );
      const other = RadioStation(
        id: 'a',
        name: 'A',
        streamUrl: 'https://s.test/a',
        languages: ['ca'],
        tags: ['news'],
      );
      expect(one, same);
      expect(one.hashCode, same.hashCode);
      expect(one, isNot(other));
    });

    test('the media id has no URL', () {
      expect(radioMediaId('curated:es-rac1'), 'radio:curated:es-rac1');
    });

    test('the reconnect schedule is bounded and grows', () {
      expect(liveReconnectDelays, isNotEmpty);
      for (var i = 1; i < liveReconnectDelays.length; i++) {
        expect(liveReconnectDelays[i], greaterThan(liveReconnectDelays[i - 1]));
      }
    });

    test('playlist URLs are .pls and .m3u, not HLS or streams', () {
      expect(isPlaylistUrl(Uri.parse('https://a.test/x.pls')), isTrue);
      expect(isPlaylistUrl(Uri.parse('https://a.test/x.M3U?tok=1')), isTrue);
      expect(isPlaylistUrl(Uri.parse('https://a.test/x.m3u8')), isFalse);
      expect(isPlaylistUrl(Uri.parse('https://a.test/stream')), isFalse);
    });

    test('a PLS names its first stream', () {
      final base = Uri.parse('https://a.test/p.pls');
      expect(
        firstStreamOfPlaylist(
          '[playlist]\r\nnumberofentries=2\r\nFILE1 = http://s.test/1\r\n'
          'File2=http://s.test/2\r\n',
          base,
        ),
        Uri.parse('http://s.test/1'),
      );
    });

    test('an M3U names its first stream; relative ones resolve', () {
      final base = Uri.parse('https://a.test/dir/p.m3u');
      expect(
        firstStreamOfPlaylist('#EXTM3U\n\n#EXTINF:1,x\n../live\n', base),
        Uri.parse('https://a.test/live'),
      );
    });

    test('only http and https streams count', () {
      final base = Uri.parse('https://a.test/p.m3u');
      expect(firstStreamOfPlaylist('rtsp://s.test/1\n', base), isNull);
      expect(
        firstStreamOfPlaylist('rtsp://s.test/1\nhttps://s.test/2\n', base),
        Uri.parse('https://s.test/2'),
      );
      expect(firstStreamOfPlaylist('#EXTM3U\n', base), isNull);
      expect(firstStreamOfPlaylist('', base), isNull);
    });
  });

  group('listening position', () {
    late FakeEpisodeStateRepository states;
    late ListeningProgressTracker tracker;

    setUp(() {
      states = FakeEpisodeStateRepository();
      tracker = ListeningProgressTracker(player, states);
    });
    tearDown(() => tracker.dispose());

    test('a station playing for minutes saves nothing', () async {
      await player.playStation(station);
      await moveTo(s(0));
      await moveTo(s(600));
      await moveTo(s(1200));
      player.emit(player.state.copyWith(playing: false));
      await pumpEventQueue();
      await tracker.flush();
      expect(states.savePositionCalls, isEmpty);
      expect(states.markPlayedCalls, isEmpty);
    });

    test('a station that "completes" is not marked played', () async {
      await player.playStation(station);
      await moveTo(s(5));
      player.emit(player.state.copyWith(completed: true, playing: false));
      await pumpEventQueue();
      expect(states.markPlayedCalls, isEmpty);
    });

    test('the episode a station replaces keeps its last position', () async {
      await startEpisode(a, s(100));
      await moveTo(s(130));
      expect(states.savePositionCalls.last, (podcast.feedUrl, 'A', s(130)));
      await moveTo(s(133));
      final saved = states.savePositionCalls.length;

      await player.playStation(station);
      await pumpEventQueue();
      expect(states.savePositionCalls.length, saved + 1);
      expect(states.savePositionCalls.last, (podcast.feedUrl, 'A', s(133)));
      await moveTo(s(900));
      expect(states.savePositionCalls.length, saved + 1);
    });

    test('regression: an episode after a station saves its position', () async {
      await player.playStation(station);
      await pumpEventQueue();
      await startEpisode(b, s(10));
      await moveTo(s(11));
      expect(states.savePositionCalls, isEmpty);
      await moveTo(s(15));
      expect(states.savePositionCalls, [(podcast.feedUrl, 'B', s(15))]);
    });

    test('regression: the same episode before and after a station', () async {
      await startEpisode(a, s(100));
      await moveTo(s(110));
      await player.playStation(station);
      await pumpEventQueue();
      final saved = states.savePositionCalls.length;

      await startEpisode(a, s(110));
      await moveTo(s(111));
      expect(states.savePositionCalls.length, saved);
      await moveTo(s(116));
      expect(states.savePositionCalls.last, (podcast.feedUrl, 'A', s(116)));
    });

    test('regression: an episode that completes is marked played', () async {
      await startEpisode(a, s(10));
      await moveTo(s(20));
      player.emit(player.state.copyWith(completed: true, playing: false));
      await pumpEventQueue();
      expect(states.markPlayedCalls, [(podcast.feedUrl, 'A')]);
    });
  });

  group('listening history', () {
    late FakeHistoryRepository history;
    late ListeningHistoryRecorder recorder;

    setUp(() {
      history = FakeHistoryRepository();
      recorder = ListeningHistoryRecorder(player, history);
    });
    tearDown(() => recorder.dispose());

    Future<void> playFor(int seconds) async {
      var left = seconds;
      while (left > 0) {
        final step = left < 5 ? left : 5;
        await moveTo(player.state.position + s(step));
        left -= step;
      }
    }

    test('a station is never recorded, however long it plays', () async {
      await player.playStation(station);
      await moveTo(Duration.zero);
      await playFor(600);
      await recorder.flush();
      expect(history.recorded, isEmpty);
    });

    test(
      'regression: an episode after a station is recorded at 30 s',
      () async {
        await player.playStation(station);
        await playFor(60);
        await startEpisode(a);
        await playFor(29);
        expect(history.recorded, isEmpty);
        await playFor(1);
        await recorder.flush();
        expect(history.recorded.map((r) => r.$2.guid), ['A']);
      },
    );
  });

  group('listening statistics', () {
    late FakeListeningStatsRepository repo;
    late ListeningStatsAccumulator stats;
    late DateTime clock;

    setUp(() {
      clock = DateTime(2026, 5, 1, 10);
      repo = FakeListeningStatsRepository();
      stats = ListeningStatsAccumulator(player, repo, now: () => clock);
    });
    tearDown(() => stats.dispose());

    Future<void> playFor(int seconds) async {
      for (var i = 0; i < seconds; i += 5) {
        clock = clock.add(const Duration(seconds: 5));
        await moveTo(player.state.position + s(5));
      }
    }

    test('a station counts nothing and writes nothing', () async {
      await player.playStation(station);
      await moveTo(Duration.zero);
      await playFor(120);
      await stats.flush();
      expect(repo.addCalls, 0);
    });

    test('regression: an episode after a station is counted', () async {
      await player.playStation(station);
      await playFor(60);
      await startEpisode(a);
      await playFor(30);
      await stats.flush();
      expect(repo.totals[('2026-05-01', podcast.feedUrl)]?[0], 30000);
      expect(repo.totals.keys.map((k) => k.$2), [podcast.feedUrl]);
    });
  });

  group('queue', () {
    late FakeQueueRepository queue;
    late SleepTimer sleep;
    late QueueAdvancer advancer;

    setUp(() {
      queue = FakeQueueRepository([(podcast, b)]);
      sleep = SleepTimer(player, flush: () async {});
      advancer = QueueAdvancer(
        player: player,
        queue: queue,
        settings: FakePlaybackSettingsRepository(),
        sleepTimer: sleep,
        podcasts: () => FakePodcastRepository(),
        states: () => FakeEpisodeStateRepository(),
      );
    });
    tearDown(() async {
      await advancer.dispose();
      await sleep.dispose();
    });

    test(
      'a station never advances the queue, even reported completed',
      () async {
        await player.playStation(station);
        player.emit(player.state.copyWith(playing: false, completed: true));
        await pumpEventQueue();
        expect(player.playCalls, isEmpty);
        expect([for (final e in queue.current) e.episode.guid], ['B']);
        expect(advancer.hasNext, isTrue);
      },
    );

    test('playing a station leaves the queue as it is', () async {
      await startEpisode(a);
      await player.playStation(station);
      await pumpEventQueue();
      expect(queue.writes, isEmpty);
      expect([for (final e in queue.current) e.episode.guid], ['B']);
    });

    test(
      'regression: an episode that completes plays the next queued',
      () async {
        await player.playStation(station);
        await startEpisode(a);
        player.emit(player.state.copyWith(playing: false, completed: true));
        await pumpEventQueue();
        expect([for (final (_, e) in player.playCalls) e.guid], ['A', 'B']);
        expect(queue.current, isEmpty);
      },
    );
  });

  group('bookmarks', () {
    test('a station cannot be bookmarked', () async {
      final repository = FakeBookmarkRepository();
      await player.playStation(station);
      expect(await bookmarkNow(player, repository), isNull);
      expect(repository.writes, isEmpty);
    });

    test('regression: an episode after a station is bookmarked', () async {
      final repository = FakeBookmarkRepository();
      await player.playStation(station);
      await startEpisode(a, s(42));
      final bookmark = await bookmarkNow(player, repository);
      expect(bookmark, isNotNull);
      expect(bookmark!.guid, 'A');
      expect(bookmark.position, s(42));
    });
  });
}
