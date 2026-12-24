import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_browse_source.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/player/browse_media_items.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart' show MemoryLastStationStore;
import '../database/drift_queue_repository_test.dart' show subscribeAll;
import 'episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, idOf, show;
import 'episode_audio_handler_radio_test.dart' show FakeRadioSource, st;
import 'episode_audio_handler_recent_test.dart' show GatedSource;

/// Resumption from the system and the car (I58): the media button, the
/// recording of the last station without the phone UI, and prepare.
const _strings = BrowseStrings(
  upNext: 'Up Next',
  continueListening: 'Continue listening',
  library: 'Library',
  lists: 'Lists',
  episodeCount: _count,
  live: 'En directo',
  stations: 'Emisoras',
  featured: 'Destacadas',
);

String _count(int n) => '$n episodes';

class CountingStore extends MemoryLastStationStore {
  CountingStore([super.value]);
  var writes = 0;
  var clears = 0;

  @override
  Future<void> write(LastStation last) {
    writes++;
    return super.write(last);
  }

  @override
  Future<void> clear() {
    clears++;
    return super.clear();
  }
}

BrowseData _started(List<String> guids) => BrowseData(
  subscriptions: [show],
  started: [
    for (final g in guids)
      StartedEpisode(EpisodeRef(show.feedUrl, g), const Duration(minutes: 2)),
  ],
  states: {
    for (final g in guids)
      EpisodeRef(show.feedUrl, g): const EpisodeState(
        position: Duration(minutes: 2),
      ),
  },
);

void main() {
  late FakeEpisodePlayer player;
  late FakeBrowseSource source;
  late CountingStore store;
  late EpisodeAudioHandler handler;

  void setUpHandler(
    BrowseData data, {
    LastStation? last,
    bool record = false,
    FakeBrowseSource Function(BrowseData)? sourceFor,
  }) {
    player = FakeEpisodePlayer();
    source = (sourceFor ?? FakeBrowseSource.new)(data);
    store = CountingStore(last);
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: source,
      radio: FakeRadioSource(),
      lastStation: store,
      recordLastStation: record,
      browseStrings: () => _strings,
      browseDebounce: Duration.zero,
    );
  }

  tearDown(() async {
    await handler.dispose();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  group('the media button', () {
    test(
      'a toggle with nothing loaded does nothing (a Pause key too)',
      () async {
        setUpHandler(_started(['2']));
        await handler.click();
        await settle();
        expect(player.playCalls, isEmpty);
        expect(player.stationCalls, isEmpty);
        expect(player.resumeCalls, 0);
        expect(player.pauseCalls, 0);
      },
    );

    test('a toggle pauses what plays and resumes what is paused', () async {
      setUpHandler(_started(['2']));
      await player.play(show, show.episodes[1]);
      handler.playbackState.add(
        handler.playbackState.value.copyWith(playing: true),
      );
      await handler.click();
      expect(player.pauseCalls, 1);
      handler.playbackState.add(
        handler.playbackState.value.copyWith(playing: false),
      );
      await handler.click();
      expect(player.resumeCalls, 1);
    });

    test('an explicit play request still cold-resumes', () async {
      setUpHandler(_started(['2']));
      await handler.play();
      expect(player.playCalls.single.$2.guid, '2');
    });
  });

  group('the last station is recorded without the phone UI', () {
    test('a station that loads is kept', () async {
      setUpHandler(BrowseData(subscriptions: [show]), record: true);
      await player.playStation(st(3));
      await settle();
      expect(store.value!.station.id, 'id-3');
      expect(store.writes, 1);
    });

    test('an episode that loads after it clears it', () async {
      setUpHandler(
        BrowseData(subscriptions: [show]),
        record: true,
        last: LastStation(st(3), DateTime(2026)),
      );
      await player.play(show, show.episodes[0]);
      await settle();
      expect(store.value, isNull);
      expect(store.clears, 1);
    });

    test('a position tick or pause of the same load writes nothing', () async {
      setUpHandler(BrowseData(subscriptions: [show]), record: true);
      await player.playStation(st(3));
      await settle();
      await player.pause();
      await player.resume();
      await settle();
      expect(store.writes, 1);
      expect(store.clears, 0);
    });

    test(
      'an automatic reconnect of the same episode records nothing',
      () async {
        setUpHandler(BrowseData(subscriptions: [show]), record: true);
        await player.play(show, show.episodes[0]);
        await settle();
        expect(store.clears, 1);
        player.emit(
          PlaybackState(
            podcast: show,
            episode: show.episodes[0],
            loadId: 99,
            waitingForNetwork: true,
          ),
        );
        await settle();
        expect(store.clears, 1);
      },
    );

    test('without the option the handler writes nothing', () async {
      setUpHandler(BrowseData(subscriptions: [show]));
      await player.playStation(st(3));
      await player.play(show, show.episodes[0]);
      await settle();
      expect(store.writes, 0);
      expect(store.clears, 0);
    });
  });

  group('prepare', () {
    test(
      'prepareFromMediaId shows the item paused and loads nothing',
      () async {
        setUpHandler(_started(['2']));
        await handler.prepareFromMediaId(idOf(show, '3'));
        expect(handler.mediaItem.value?.id, idOf(show, '3'));
        expect(handler.playbackState.value.playing, isFalse);
        expect(player.playCalls, isEmpty);
        expect(player.stationCalls, isEmpty);
      },
    );

    test('play then starts what was prepared, not the recent item', () async {
      setUpHandler(_started(['2']));
      await handler.prepareFromMediaId(idOf(show, '3'));
      await handler.play();
      expect(player.playCalls.single.$2.guid, '3');
    });

    test('prepare() shows the recent item; play then starts it', () async {
      setUpHandler(_started(['2']));
      await handler.prepare();
      expect(handler.mediaItem.value?.id, idOf(show, '2'));
      expect(handler.playbackState.value.playing, isFalse);
      expect(player.playCalls, isEmpty);
      await handler.play();
      expect(player.playCalls.single.$2.guid, '2');
    });

    test('prepare() with a recent station', () async {
      setUpHandler(
        BrowseData(subscriptions: [show]),
        last: LastStation(st(5), DateTime(2026)),
      );
      await handler.prepare();
      expect(handler.mediaItem.value?.id, 'radio:id-5');
      expect(player.stationCalls, isEmpty);
      await handler.play();
      expect(player.stationCalls.map((s) => s.id), ['id-5']);
    });

    test('prepare() with nothing played shows nothing', () async {
      setUpHandler(BrowseData(subscriptions: [show]));
      await handler.prepare();
      expect(handler.mediaItem.value, isNull);
    });

    test('prepare() with an episode loaded changes nothing', () async {
      setUpHandler(_started(['2']));
      await player.play(show, show.episodes[0]);
      await settle();
      final before = handler.mediaItem.value;
      await handler.prepare();
      expect(handler.mediaItem.value, before);
      expect(player.playCalls, hasLength(1));
    });

    for (final holdFrom in [1, 2]) {
      void arm() => setUpHandler(
        _started(['2']),
        sourceFor: (d) => GatedSource(d, holdFrom: holdFrom),
      );

      Future<void> release() async {
        (source as GatedSource).release();
        await settle();
      }

      test('a pause cancels a pending prepare (tree $holdFrom)', () async {
        arm();
        final pending = handler.prepare();
        await handler.pause();
        await release();
        await pending;
        expect(handler.mediaItem.value, isNull);
      });

      test('a chosen item cancels a pending prepareFromMediaId '
          '(tree $holdFrom)', () async {
        arm();
        final pending = handler.prepareFromMediaId(idOf(show, '3'));
        final chosen = handler.playFromMediaId(idOf(show, '1'));
        await release();
        await Future.wait([pending, chosen]);
        expect(handler.mediaItem.value?.id, isNot(idOf(show, '3')));
        expect(player.playCalls.map((c) => c.$2.guid), ['1']);
      });
    }
  });

  group('what the resume reads from the real database', () {
    late AppDatabase db;
    late DriftEpisodeStateRepository states;
    final podcast = Podcast(
      feedUrl: Uri.parse('https://show.test/feed'),
      title: 'Show',
      episodes: [
        for (final g in ['a', 'b'])
          Episode(
            guid: g,
            title: 'Episode $g',
            enclosure: Enclosure(url: Uri.parse('https://cdn.test/$g.mp3')),
          ),
      ],
    );

    late EpisodeAudioHandler real;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final podcasts = await subscribeAll(db, [podcast]);
      states = DriftEpisodeStateRepository(db);
      real = EpisodeAudioHandler(
        FakeEpisodePlayer(),
        flush: () async {},
        browse: DriftBrowseSource(
          db: db,
          podcasts: podcasts,
          queue: DriftQueueRepository(db),
          states: states,
        ),
        browseStrings: () => _strings,
        browseDebounce: Duration.zero,
      );
    });

    tearDown(() async {
      await real.dispose();
      await db.close();
    });

    Future<List<audio.MediaItem>> recent() =>
        real.getChildren(audio.AudioService.recentRootId);

    test('a started episode is offered with its position', () async {
      await states.savePosition(
        podcast.feedUrl,
        'a',
        const Duration(minutes: 1),
      );
      final item = (await recent()).single;
      expect(item.title, 'Episode a');
      expect(item.extras![playbackStatusExtra], 1);
    });

    test('a finished episode is not offered', () async {
      await states.savePosition(
        podcast.feedUrl,
        'a',
        const Duration(minutes: 1),
      );
      expect(await recent(), hasLength(1));
      await states.markPlayed(podcast.feedUrl, 'a');
      expect(await recent(), isEmpty);
    });

    test('an archived episode is not offered', () async {
      await states.savePosition(
        podcast.feedUrl,
        'a',
        const Duration(minutes: 1),
      );
      expect(await recent(), hasLength(1));
      await states.archive(podcast.feedUrl, 'a');
      expect(await recent(), isEmpty);
    });

    test(
      'the next started episode is offered when the first finished',
      () async {
        await states.savePosition(
          podcast.feedUrl,
          'a',
          const Duration(minutes: 1),
        );
        await states.savePosition(
          podcast.feedUrl,
          'b',
          const Duration(minutes: 2),
        );
        expect((await recent()).single.title, 'Episode b');
        await states.markPlayed(podcast.feedUrl, 'b');
        expect((await recent()).single.title, 'Episode a');
      },
    );
  });

  test(
    'the recent id removes the queue entry and loads at the saved offset',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final podcasts = await subscribeAll(db, [show]);
      final states = DriftEpisodeStateRepository(db);
      final queue = DriftQueueRepository(db);
      final stored = (await podcasts.watchSubscriptions().first).single;
      final episode = stored.episodes.firstWhere((e) => e.guid == '2');
      await queue.addLast(stored, episode);
      await states.savePosition(
        show.feedUrl,
        '2',
        const Duration(seconds: 137),
      );
      final engine = FakePlaybackEngine('standard');
      final real = JustAudioEpisodePlayer(
        engine: engine,
        states: states,
        podcastSettings: FakePodcastPlaybackSettingsRepository(),
      );
      addTearDown(real.dispose);
      final sleep = SleepTimer(real, flush: () async {});
      addTearDown(sleep.dispose);
      final advancer = QueueAdvancer(
        player: real,
        queue: queue,
        settings: FakePlaybackSettingsRepository(),
        sleepTimer: sleep,
        podcasts: () => FakePodcastRepository([show]),
        states: () => states,
      );
      addTearDown(advancer.dispose);
      final h = EpisodeAudioHandler(
        real,
        flush: () async {},
        queue: advancer,
        browse: DriftBrowseSource(
          db: db,
          podcasts: podcasts,
          queue: queue,
          states: states,
        ),
        browseStrings: () => _strings,
        browseDebounce: Duration.zero,
      );
      addTearDown(h.dispose);

      final item = (await h.getChildren(audio.AudioService.recentRootId))
          .single;
      await h.playFromMediaId(item.id);
      await pumpEventQueue();
      expect(engine.loads, hasLength(1));
      expect(engine.loads.single.$3, const Duration(seconds: 137));
      expect(engine.playCalls, 1);
      expect(await queue.watch().first, isEmpty);
    },
  );
}
