import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/data/player/stream_resolver.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';

/// Live radio in the playback core (T3 of `odd/tasks/live-radio.md`, S4.6):
/// a station is a live item with no duration, seek or saved state, ICY titles,
/// playlists and HLS, and automatic reconnects with a bounded backoff.
void main() {
  const station = RadioStation(
    id: 'uuid-1',
    name: 'Radio Uno',
    streamUrl: 'https://live.test/uno',
    favicon: 'https://live.test/uno.png',
  );
  const other = RadioStation(
    id: 'uuid-2',
    name: 'Radio Dos',
    streamUrl: 'https://live.test/dos',
  );
  final podcast = Podcast(
    feedUrl: Uri.parse('https://x.test/feed'),
    title: 'Show',
  );
  final episode = Episode(
    guid: 'ep1',
    title: 'Episode',
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/ep1.mp3')),
  );

  late FakePlaybackEngine engine;
  late FakeEpisodeStateRepository states;
  late FakePodcastPlaybackSettingsRepository settings;
  late FakeLocalEpisodeFiles files;

  JustAudioEpisodePlayer makeCore({http.Client? client}) =>
      JustAudioEpisodePlayer(
        engine: engine,
        states: states,
        podcastSettings: settings,
        localFiles: files,
        streamResolver: StreamResolver(
          createClient: () =>
              client ?? MockClient((_) async => http.Response('', 404)),
        ),
      );

  JustAudioEpisodePlayer build(FakeAsync async) {
    final player = makeCore();
    async.flushMicrotasks();
    return player;
  }

  /// The stream reports it plays (ready, not loading).
  void streamPlays(FakeAsync async) {
    engine.statusCtl.add(const EngineStatus(playing: true));
    async.flushMicrotasks();
  }

  /// The station ended.
  void streamEnds(FakeAsync async) {
    engine.statusCtl.add(const EngineStatus(playing: false, completed: true));
    async.flushMicrotasks();
  }

  setUp(() {
    engine = FakePlaybackEngine('standard');
    states = FakeEpisodeStateRepository();
    settings = FakePodcastPlaybackSettingsRepository();
    files = FakeLocalEpisodeFiles();
  });

  group('a station is a live item', () {
    test('loads as a live stream: no duration, no position, plays', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();

        expect(engine.liveLoads, [('https://live.test/uno', false)]);
        expect(engine.loads, isEmpty);
        expect(engine.playCalls, 1);
        final s = player.state;
        expect(s.live, isTrue);
        expect(s.station, station);
        expect(s.duration, isNull);
        expect(s.position, Duration.zero);
        expect(s.completed, isFalse);
        expect(s.playing, isTrue);
        expect(s.episode!.title, 'Radio Uno');
        expect(s.podcast!.title, 'Radio Uno');
        expect(s.episode!.imageUrl, Uri.parse('https://live.test/uno.png'));
        expect(s.podcast!.feedUrl.scheme, 'radio');
      });
    });

    test('seek does nothing and position and duration reports are ignored', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        unawaited(player.seek(const Duration(minutes: 5)));
        engine.positionCtl.add(const Duration(minutes: 5));
        engine.durationCtl.add(const Duration(hours: 1));
        async.flushMicrotasks();

        expect(engine.seeks, isEmpty);
        expect(player.state.seekCount, 0);
        expect(player.state.position, Duration.zero);
        expect(player.state.duration, isNull);
      });
    });

    test('a station never completes: the end reconnects instead', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        streamEnds(async);
        expect(player.state.completed, isFalse);
        expect(player.state.error, isNull);
      });
    });

    test('plays at normal speed and gives the speed back to an episode', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.setSpeed(1.5));
        async.flushMicrotasks();
        expect(engine.speeds, [1.5]);

        unawaited(player.playStation(station));
        async.flushMicrotasks();
        expect(engine.speeds, [1.5, 1.0]);
        expect(player.state.speed, 1.0);

        // A change of the global speed waits while a station plays.
        unawaited(player.setSpeed(2.0));
        async.flushMicrotasks();
        expect(engine.speeds, [1.5, 1.0]);
        expect(player.state.speed, 1.0);

        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        expect(engine.speeds.last, 2.0);
        expect(player.state.speed, 2.0);
      });
    });

    test('replaces the episode and lets go of its pin', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        expect(files.pinCalls.map((c) => c.$1), ['pin']);

        unawaited(player.playStation(station));
        async.flushMicrotasks();
        expect(files.pinCalls.map((c) => c.$1), ['pin', 'unpin']);
        expect(player.state.live, isTrue);
        expect(player.state.station, station);
      });
    });

    test('no intro skip, no saved state read, no chapters', () {
      fakeAsync((async) {
        settings.seed(
          Uri.parse('radio:uuid-1'),
          const PodcastPlaybackSettings(skipIntroSeconds: 30),
        );
        states.seed(
          Uri.parse('radio:uuid-1'),
          'uuid-1',
          const EpisodeState(position: Duration(minutes: 3)),
        );
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();

        expect(engine.seeks, isEmpty);
        expect(player.state.position, Duration.zero);
        expect(player.state.skipped, Duration.zero);
        expect(player.state.chapters, isEmpty);
      });
    });
  });

  group('playlists and HLS', () {
    // Real time: reading a response body does not run under fake time.
    RadioStation named(String url, {bool hls = false}) =>
        RadioStation(id: 'p', name: 'P', streamUrl: url, hls: hls);

    Future<JustAudioEpisodePlayer> play(
      String url,
      http.Client client, {
      bool hls = false,
    }) async {
      final player = makeCore(client: client);
      addTearDown(player.dispose);
      await player.playStation(named(url, hls: hls));
      await pumpEventQueue();
      return player;
    }

    test('.pls is replaced by its first stream', () async {
      final requested = <Uri>[];
      final client = MockClient((request) async {
        requested.add(request.url);
        return http.Response(
          '[playlist]\nNumberOfEntries=2\n'
          'File1=https://stream.test/one.mp3\nTitle1=One\n'
          'File2=https://stream.test/two.mp3\n',
          200,
          headers: {'content-type': 'audio/x-scpls'},
        );
      });
      await play('https://live.test/p.pls', client);

      expect(requested, [Uri.parse('https://live.test/p.pls')]);
      expect(engine.liveLoads, [('https://stream.test/one.mp3', false)]);
    });

    test('.m3u is replaced by its first stream, comments skipped', () async {
      final client = MockClient(
        (_) async => http.Response(
          '#EXTM3U\n#EXTINF:-1,Radio\nhttps://stream.test/m.aac\n',
          200,
          headers: {'content-type': 'text/plain'},
        ),
      );
      await play('https://live.test/p.m3u', client);

      expect(engine.liveLoads, [('https://stream.test/m.aac', false)]);
    });

    test('a .m3u URL that serves audio is the stream itself', () async {
      final client = MockClient(
        (_) async => http.Response(
          'ICY-AUDIO',
          200,
          headers: {'content-type': 'audio/mpeg'},
        ),
      );
      await play('https://live.test/p.m3u', client);

      expect(engine.liveLoads, [('https://live.test/p.m3u', false)]);
    });

    test(
      'a playlist that names no stream counts as a failed attempt',
      () async {
        final client = MockClient((_) async => http.Response('#EXTM3U\n', 200));
        final player = await play('https://live.test/p.m3u', client);

        expect(engine.liveLoads, isEmpty);
        expect(player.state.waitingForNetwork, isTrue);
        expect(player.state.error, isNull);
      },
    );

    test('a plain stream URL is not fetched', () async {
      var fetched = 0;
      final client = MockClient((_) async {
        fetched++;
        return http.Response('', 200);
      });
      await play('https://live.test/stream.mp3', client);

      expect(fetched, 0);
      expect(engine.liveLoads, [('https://live.test/stream.mp3', false)]);
    });

    test('an HLS station loads as HLS', () async {
      final client = MockClient((_) async => http.Response('', 404));
      await play('https://live.test/index', client, hls: true);

      expect(engine.liveLoads, [('https://live.test/index', true)]);
    });
  });

  group('now playing (ICY)', () {
    test('the stream title is the live title, trimmed', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        expect(player.state.liveTitle, isNull);

        engine.icyCtl.add('  Artist - Song  ');
        async.flushMicrotasks();
        expect(player.state.liveTitle, 'Artist - Song');

        engine.icyCtl.add('Next - Track');
        async.flushMicrotasks();
        expect(player.state.liveTitle, 'Next - Track');
      });
    });

    test('an empty or missing title clears it', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        engine.icyCtl.add('Artist - Song');
        async.flushMicrotasks();

        engine.icyCtl.add('  ');
        async.flushMicrotasks();
        expect(player.state.liveTitle, isNull);

        engine.icyCtl.add('Again');
        engine.icyCtl.add(null);
        async.flushMicrotasks();
        expect(player.state.liveTitle, isNull);
      });
    });

    test('another station starts without the previous title', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        engine.icyCtl.add('Artist - Song');
        async.flushMicrotasks();

        unawaited(player.playStation(other));
        async.flushMicrotasks();
        expect(player.state.station, other);
        expect(player.state.liveTitle, isNull);
      });
    });

    test('titles that arrive after an episode took over are ignored', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();

        engine.icyCtl.add('Late');
        async.flushMicrotasks();
        expect(player.state.liveTitle, isNull);
        expect(player.state.live, isFalse);
      });
    });
  });

  group('pause and resume', () {
    test('pause leaves the stream and resume reconnects at the live edge', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        unawaited(player.pause());
        async.flushMicrotasks();
        expect(engine.stopCalls, 1);
        expect(player.state.playing, isFalse);
        expect(player.state.live, isTrue);

        unawaited(player.resume());
        async.flushMicrotasks();
        expect(engine.liveLoads, hasLength(2));
        expect(player.state.playing, isTrue);
        expect(engine.playCalls, 2);
      });
    });

    test('resume while it plays does not reload', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        unawaited(player.resume());
        async.flushMicrotasks();
        expect(engine.liveLoads, hasLength(1));
      });
    });
  });

  group('reconnect', () {
    test('an ended stream reconnects after the first wait', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        final loadId = player.state.loadId;
        streamPlays(async);

        streamEnds(async);
        expect(player.state.waitingForNetwork, isTrue);
        expect(player.state.playing, isTrue);
        expect(player.state.error, isNull);
        expect(engine.stopCalls, 1);
        async.elapse(const Duration(milliseconds: 999));
        expect(engine.liveLoads, hasLength(1));

        async.elapse(const Duration(milliseconds: 1));
        expect(engine.liveLoads, hasLength(2));
        expect(engine.liveLoads.last, engine.liveLoads.first);
        expect(player.state.loadId, loadId);
        expect(player.state.station, station);

        streamPlays(async);
        expect(player.state.waitingForNetwork, isFalse);
        expect(player.state.loading, isFalse);
      });
    });

    test('a stream error reconnects too', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        engine.errorCtl.add(PlayerException(0, 'Source error', null));
        async.flushMicrotasks();
        expect(player.state.waitingForNetwork, isTrue);
        expect(player.state.error, isNull);

        async.elapse(const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(2));
      });
    });

    test('a failing load retries with a growing wait', () {
      fakeAsync((async) {
        engine.loadLiveError = PlayerException(0, 'Unreachable', null);
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        expect(engine.liveLoads, hasLength(1));

        // 1 s, 2 s, 4 s, 8 s between the attempts.
        for (final (wait, total) in [(1, 2), (2, 3), (4, 4), (8, 5)]) {
          async.elapse(Duration(seconds: wait) - const Duration(seconds: 1));
          expect(engine.liveLoads, hasLength(total - 1), reason: '$wait s');
          async.elapse(const Duration(seconds: 1));
          expect(engine.liveLoads, hasLength(total), reason: '$wait s');
        }
      });
    });

    test('after the last attempt the error state shows, once', () {
      fakeAsync((async) {
        engine.loadLiveError = PlayerException(0, 'Unreachable', null);
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();

        async.elapse(const Duration(minutes: 5));
        // The first load and one per wait.
        expect(engine.liveLoads, hasLength(1 + liveReconnectDelays.length));
        final s = player.state;
        expect(s.error, isNotNull);
        expect(s.playing, isFalse);
        expect(s.loading, isFalse);
        expect(s.waitingForNetwork, isFalse);
        expect(s.live, isTrue);

        async.elapse(const Duration(minutes: 5));
        expect(engine.liveLoads, hasLength(1 + liveReconnectDelays.length));
      });
    });

    test('an end that cannot be reconnected shows the connection error', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        // Every reconnect ends at once.
        engine.onLoad = () => Timer.run(() => streamEnds(async));
        streamEnds(async);
        async.elapse(const Duration(minutes: 5));
        expect(player.state.error, isA<AudioConnectionLost>());
        expect(player.state.playing, isFalse);
      });
    });

    test('play after the error starts over with all the attempts', () {
      fakeAsync((async) {
        engine.loadLiveError = PlayerException(0, 'Unreachable', null);
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 5));
        expect(player.state.error, isNotNull);
        final loads = engine.liveLoads.length;

        engine.loadLiveError = null;
        unawaited(player.resume());
        async.flushMicrotasks();
        expect(engine.liveLoads, hasLength(loads + 1));
        expect(player.state.error, isNull);
        streamPlays(async);
        expect(player.state.playing, isTrue);
      });
    });

    test('a stream that plays steadily gets all the attempts again', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        // Drop, reconnect (1 s wait), drop again, reconnect (2 s wait).
        streamEnds(async);
        async.elapse(const Duration(seconds: 1));
        streamPlays(async);
        async.elapse(liveStableAfter);
        streamEnds(async);
        // The attempts started over: the wait is the first one, not the 2nd.
        async.elapse(const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(3));
      });
    });

    test('a stream that flaps keeps using up the attempts', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);

        streamEnds(async);
        async.elapse(const Duration(seconds: 1));
        streamPlays(async);
        // Plays for less than liveStableAfter, then drops: the wait grows.
        async.elapse(const Duration(seconds: 5));
        streamEnds(async);
        async.elapse(const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(2));
        async.elapse(const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(3));
      });
    });

    test('a load that never starts counts as dropped after 30 s', () {
      fakeAsync((async) {
        engine.loadGate = Completer<void>().future;
        final player = build(async);
        unawaited(player.playStation(station));
        async.elapse(audioStartTimeout - const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(1));
        expect(player.state.error, isNull);

        async.elapse(const Duration(seconds: 1));
        expect(player.state.waitingForNetwork, isTrue);
        expect(engine.stopCalls, 1);
        engine.loadGate = null;
        async.elapse(const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(2));
      });
    });

    test('stops when the user pauses', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);
        streamEnds(async);

        unawaited(player.pause());
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 5));
        expect(engine.liveLoads, hasLength(1));
        expect(player.state.playing, isFalse);
        expect(player.state.waitingForNetwork, isFalse);
        expect(player.state.error, isNull);
      });
    });

    test('a late end after a pause does not reconnect', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);
        unawaited(player.pause());
        async.flushMicrotasks();

        streamEnds(async);
        engine.errorCtl.add(PlayerException(0, 'late', null));
        async.elapse(const Duration(minutes: 5));
        expect(engine.liveLoads, hasLength(1));
        expect(player.state.playing, isFalse);
      });
    });

    test('stops when an episode is played instead', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);
        streamEnds(async);

        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 5));
        expect(engine.liveLoads, hasLength(1));
        expect(engine.loads.single.$2, 'https://cdn.test/ep1.mp3');
        expect(player.state.live, isFalse);
        expect(player.state.episode, episode);
      });
    });

    test('stops when another station is played instead', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        streamPlays(async);
        streamEnds(async);

        unawaited(player.playStation(other));
        async.flushMicrotasks();
        streamPlays(async);
        async.elapse(const Duration(minutes: 5));
        expect(engine.liveLoads, [
          ('https://live.test/uno', false),
          ('https://live.test/dos', false),
        ]);
        expect(player.state.station, other);
      });
    });
  });

  group('episodes are unchanged by the station path', () {
    test('an episode after a station starts at its saved position', () {
      fakeAsync((async) {
        states.seed(
          podcast.feedUrl,
          'ep1',
          const EpisodeState(position: Duration(minutes: 7)),
        );
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();

        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        expect(engine.loads.single.$3, const Duration(minutes: 7));
        expect(player.state.station, isNull);
        expect(player.state.live, isFalse);
        expect(player.state.position, const Duration(minutes: 7));
      });
    });

    test('an episode after a station still seeks', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();

        unawaited(player.seek(const Duration(minutes: 2)));
        async.flushMicrotasks();
        expect(engine.seeks, [const Duration(minutes: 2)]);
        expect(player.state.seekCount, 1);
      });
    });

    test('an episode after a station still skips its intro', () {
      fakeAsync((async) {
        settings.seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(skipIntroSeconds: 20),
        );
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();

        expect(engine.seeks, [const Duration(seconds: 20)]);
        expect(player.state.skipped, const Duration(seconds: 20));
      });
    });

    test('an episode after a station still ends at its outro', () {
      fakeAsync((async) {
        settings.seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(skipOutroSeconds: 30),
        );
        final player = build(async);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        engine.durationCtl.add(const Duration(minutes: 10));
        engine.statusCtl.add(const EngineStatus(playing: true));
        engine.bufferedCtl.add(Duration.zero);
        engine.bufferedCtl.add(const Duration(minutes: 10));
        async.flushMicrotasks();
        expect(player.state.completed, isFalse);

        engine.positionCtl.add(const Duration(minutes: 9, seconds: 45));
        async.flushMicrotasks();
        expect(player.state.completed, isTrue);
        expect(player.state.skipped, const Duration(seconds: 15));
      });
    });

    test('an episode never reconnects when its stream ends', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        engine.statusCtl.add(const EngineStatus(playing: true));
        async.flushMicrotasks();
        engine.bufferedCtl.add(Duration.zero);
        engine.bufferedCtl.add(const Duration(minutes: 10));
        engine.positionCtl.add(const Duration(seconds: 5));
        async.flushMicrotasks();

        engine.statusCtl.add(
          const EngineStatus(playing: false, completed: true),
        );
        async.elapse(const Duration(minutes: 1));
        expect(player.state.completed, isTrue);
        expect(engine.loads, hasLength(1));
        expect(engine.liveLoads, isEmpty);
      });
    });

    test('the global speed setting still reaches an episode', () {
      fakeAsync((async) {
        final player = build(async);
        unawaited(player.setSpeed(1.5));
        unawaited(player.play(podcast, episode));
        async.flushMicrotasks();
        expect(player.state.speed, 1.5);
        expect(engine.speeds, [1.5]);
        expect(defaultSpeed, 1.0);
      });
    });
  });

  group('the engine seam', () {
    test('a station on an engine without live support is an error', () {
      fakeAsync((async) {
        final plain = _PlainEngine();
        final player = JustAudioEpisodePlayer(engine: plain);
        unawaited(player.playStation(station));
        async.flushMicrotasks();
        expect(player.state.error, isNotNull);
        expect(player.state.playing, isFalse);
        expect(plain.plays, 0);
      });
    });
  });
}

/// An engine that is not a [LiveStreamEngine]: [FakePlaybackEngine] without
/// the live half.
class _PlainEngine implements PlaybackEngine {
  final _inner = FakePlaybackEngine('plain');
  var plays = 0;

  @override
  bool get appliesEffects => false;
  @override
  Stream<EngineStatus> get statuses => _inner.statuses;
  @override
  Stream<Duration> get positions => _inner.positions;
  @override
  Stream<Duration> get bufferedPositions => _inner.bufferedPositions;
  @override
  Stream<Duration?> get durations => _inner.durations;
  @override
  Stream<Object> get errors => _inner.errors;
  @override
  Stream<Duration> get trimmed => _inner.trimmed;
  @override
  Future<Duration?> loadFile(String path, {Duration? start}) =>
      _inner.loadFile(path, start: start);
  @override
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  }) => _inner.loadUrl(url, headers: headers, start: start);
  @override
  Future<void> play() async => plays++;
  @override
  Future<void> pause() => _inner.pause();
  @override
  Future<void> stop() => _inner.stop();
  @override
  Future<void> seek(Duration position) => _inner.seek(position);
  @override
  Future<void> setSpeed(double speed) => _inner.setSpeed(speed);
  @override
  Future<void> setVolume(double volume) => _inner.setVolume(volume);
  @override
  Future<void> dispose() => _inner.dispose();
}
