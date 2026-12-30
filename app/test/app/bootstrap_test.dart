import 'dart:async';

import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, StandardMethodCodec;

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:blackholecast/app/app.dart';
import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/radio.dart' show lastStationStoreProvider;
import 'package:blackholecast/data/widget/widget_commands.dart';
import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/local_files/local_files_episode_files.dart';
import 'package:blackholecast/domain/background_refresh.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:blackholecast/state/chapter_downloads.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/state/first_run.dart';
import 'package:blackholecast/state/whats_new.dart';
import 'package:blackholecast/app/app_info.dart' show appBuild;
import 'package:blackholecast/state/providers.dart';

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../data/database/drift_queue_repository_test.dart' show subscribeAll;
import '../support/fake_discover.dart';
import '../support/fake_folder_repository.dart';
import '../support/fake_background_refresh_scheduler.dart';
import '../support/fake_auto_downloader.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_downloader.dart';
import '../support/fake_episode_chapters.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_refresh_stamp_store.dart';
import '../support/queue_repository_contract.dart'
    show contractAlpha, contractBravo;

class _NoArtwork implements WidgetArtwork {
  @override
  Future<String?> fetch(Uri url, {bool Function()? isCurrent}) async => null;
}

class _FakeCommands implements WidgetCommandSource {
  Future<void> Function(WidgetCommand)? deliver;
  @override
  void listen(Future<void> Function(WidgetCommand command) onCommand) =>
      deliver = onCommand;
}

class _DeferredPausePlayer extends FakeEpisodePlayer {
  final pauseStarted = Completer<void>();
  @override
  Future<void> pause() async => pauseStarted.complete();
  void finishPause() => emit(state.copyWith(playing: false));
}

class _SpySink implements WidgetSink {
  final saved = <Map<String, Object?>>[];
  var refreshes = 0;
  @override
  Future<bool> hasWidgets() async => true;
  @override
  Future<void> save(Map<String, Object?> values) async => saved.add(values);
  @override
  Future<void> refresh() async => refreshes++;
}

void main() {
  late AppDatabase db;
  late FakeEpisodePlayer player;
  late FakeDownloader downloader;
  late Directory downloadsDir;
  LocalEpisodeFiles? playerFiles;
  var sessions = 0;
  var created = 0;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    downloadsDir = await Directory.systemTemp.createTemp('bootstrap_dl');
    downloader = FakeDownloader(downloadsDir.path);
    playerFiles = null;
    player = FakeEpisodePlayer();
    sessions = 0;
    created = 0;
  });
  tearDown(() async {
    await db.close();
    await downloadsDir.delete(recursive: true);
  });

  Future<List<Override>> boot({
    required Future<EpisodeAudioHandler> Function(
      EpisodeAudioHandler Function() builder,
    )
    initService,
    Future<void> Function(EpisodePlayer)? setUpSession,
    bool? nextTrackControl,
    bool? bookmarkControl,
    bool? speedControl,
    bool? queueInSession,
    BackgroundRefreshScheduler? scheduler,
    Duration? initTimeout,
    WidgetSink? widgetSink,
    WidgetCommandSource? widgetCommands,
    MethodChannel? carPlayChannel,
  }) => bootstrapAudio(
    database: db,
    createPlayer: (_, localFiles, _) {
      created++;
      playerFiles = localFiles;
      return player;
    },
    downloader: downloader,
    initService: initService,
    setUpSession: setUpSession ?? (_) async => sessions++,
    nextTrackControl: nextTrackControl,
    bookmarkControl: bookmarkControl,
    speedControl: speedControl,
    queueInSession: queueInSession,
    refreshScheduler: scheduler ?? FakeBackgroundRefreshScheduler(),
    initTimeout: initTimeout,
    widgetSink: widgetSink,
    widgetCommands: widgetCommands,
    carPlayChannel: carPlayChannel,
    widgetArtwork: _NoArtwork(),
    createClient: () => MockClient((_) async => http.Response('', 200)),
  );

  test('the welcome flag is the device settings table, never synced', () async {
    final overrides = await boot(
      initService: (_) async => throw StateError('no service'),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    final welcome = container.read(welcomeRepositoryProvider);
    expect(welcome, isA<SettingsWelcomeRepository>());
    expect(await welcome.isSeen(), isFalse);
    await welcome.markSeen();
    final row = await (db.select(
      db.settings,
    )..where((s) => s.key.equals('welcome_seen'))).getSingle();
    expect(row.value, 'true');
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test(
    'starts the widget publisher: the player state reaches the widget',
    () async {
      final sink = _SpySink();
      await boot(initService: (builder) async => builder(), widgetSink: sink);
      await pumpEventQueue();
      expect(sink.saved.first[WidgetKeys.hasEpisode], false);
      await player.play(
        Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P'),
        Episode(
          guid: 'g',
          title: 'T',
          enclosure: Enclosure(url: Uri.parse('https://x.test/a.mp3')),
        ),
      );
      await pumpEventQueue();
      expect(sink.saved.last[WidgetKeys.title], 'T');
      expect(sink.refreshes, greaterThan(1));
    },
  );

  test('widget buttons act on the player like its own buttons', () async {
    final commands = _FakeCommands();
    await boot(
      initService: (builder) async => builder(),
      widgetCommands: commands,
    );
    await pumpEventQueue();
    expect(commands.deliver, isNotNull);
    await player.play(
      Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P'),
      Episode(
        guid: 'g',
        title: 'T',
        enclosure: Enclosure(url: Uri.parse('https://x.test/a.mp3')),
      ),
    );
    await commands.deliver!(WidgetCommand.togglePlayPause);
    expect(player.pauseCalls, 1);
    await commands.deliver!(WidgetCommand.togglePlayPause);
    expect(player.resumeCalls, 1);
    await commands.deliver!(WidgetCommand.skipForward);
    expect(player.seekCalls, hasLength(1));
    expect(player.seekCalls.single, const Duration(seconds: 30));
  });

  test('widget intent waits for its delayed pause state to be saved', () async {
    final deferred = _DeferredPausePlayer();
    player = deferred;
    final sink = _SpySink();
    await boot(
      initService: (builder) async => builder(),
      widgetSink: sink,
      widgetCommands: MethodChannelWidgetCommandSource(),
    );
    await pumpEventQueue();
    await deferred.play(
      Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P'),
      Episode(
        guid: 'g',
        title: 'T',
        enclosure: Enclosure(url: Uri.parse('https://x.test/a.mp3')),
      ),
    );
    await pumpEventQueue();
    expect(sink.saved.last[WidgetKeys.playing], true);

    var answered = false;
    Object? savedAtReply;
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final reply = binding.defaultBinaryMessenger.handlePlatformMessage(
      'blackholecast/widget_commands',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('run', 'toggle'),
      ),
      (_) {
        answered = true;
        savedAtReply = sink.saved.last[WidgetKeys.playing];
      },
    );
    await deferred.pauseStarted.future;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(answered, isFalse, reason: 'the pause state has not arrived yet');

    deferred.finishPause();
    await reply;
    await pumpEventQueue();
    expect(answered, isTrue);
    expect(savedAtReply, false, reason: 'the reply comes after the save');
    expect(sink.saved.last[WidgetKeys.playing], false);
  });

  test('no widget command source on a platform without one', () async {
    // The test platform (macOS or Linux host) has no App Intents.
    await boot(initService: (builder) async => builder());
    await pumpEventQueue();
  });

  test(
    'without a configured radio API the car Library is the podcasts',
    () async {
      final overrides = await boot(initService: (builder) async => builder());
      final container = ProviderContainer(overrides: overrides);
      addTearDown(container.dispose);
      final handler = container.read(audioHandlerProvider);
      expect(await handler.getChildren('radios:featured'), isEmpty);
      expect(await handler.getChildren('tab:library'), isEmpty);
    },
  );

  test('serves CarPlay through the injected channel', () async {
    const channel = MethodChannel('blackholecast/carplay_test');
    await boot(
      initService: (builder) async => builder(),
      carPlayChannel: channel,
    );
    final reply = await TestWidgetsFlutterBinding
        .instance
        .defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('children', {'parentId': 'root'}),
          ),
          null,
        );
    final items =
        const StandardMethodCodec().decodeEnvelope(reply!) as List<Object?>;
    expect(items, hasLength(4));
  });

  test('CarPlay gets the stored playback options', () async {
    const channel = MethodChannel('blackholecast/carplay_options_test');
    final sent = <MethodCall>[];
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          sent.add(call);
          return null;
        });
    addTearDown(
      () => TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await boot(
      initService: (builder) async => builder(),
      carPlayChannel: channel,
    );
    await pumpEventQueue();
    final options = sent.firstWhere((c) => c.method == 'playbackOptions');
    expect((options.arguments as Map)['skipBackSeconds'], defaultSkipBack);
    expect((options.arguments as Map)['speeds'], speedPresets);
  });

  test('no CarPlay channel on a platform without one', () async {
    // The test host is not iOS: nothing registers `blackholecast/carplay`.
    await boot(initService: (builder) async => builder());
    final reply = await TestWidgetsFlutterBinding
        .instance
        .defaultBinaryMessenger
        .handlePlatformMessage(
          'blackholecast/carplay',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('children', {'parentId': 'root'}),
          ),
          null,
        );
    expect(reply, isNull);
  });

  test('registers the background refresh once at start', () async {
    final scheduler = FakeBackgroundRefreshScheduler();
    await boot(initService: (builder) async => builder(), scheduler: scheduler);
    await pumpEventQueue();
    expect(scheduler.calls, 1);
  });

  test('a scheduler that fails does not stop the app', () async {
    final scheduler = FakeBackgroundRefreshScheduler()
      ..failure = StateError('no workmanager');
    final overrides = await boot(
      initService: (builder) async => builder(),
      scheduler: scheduler,
    );
    await pumpEventQueue();
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(scheduler.calls, 1);
    expect(container.read(episodePlayerProvider), same(player));
  });

  test('keeps the last station played in the device database (S4.8)', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    const station = RadioStation(
      id: 'kexp',
      name: 'KEXP',
      streamUrl: 'https://radio.test/kexp',
    );
    final store = container.read(lastStationStoreProvider);
    expect(store, isA<SettingsLastStationStore>());
    await store.write(LastStation(station, DateTime.now()));
    expect((await SettingsLastStationStore(db).read())!.station, station);
  });

  test('wires the handler and the session over one player', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(created, 1);
    expect(sessions, 1);
    expect(container.read(episodePlayerProvider), same(player));
    expect(container.read(databaseProvider), same(db));
    expect(container.read(audioHandlerProvider), isA<EpisodeAudioHandler>());
  });

  test('records a listened episode in the history, even with no UI', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    final podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
    final episode = Episode(
      guid: 'g',
      title: 'E',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/g.mp3')),
    );
    await player.play(podcast, episode);
    for (var s = 5; s <= 30; s += 5) {
      player.emit(player.state.copyWith(position: Duration(seconds: s)));
      await pumpEventQueue();
    }
    await pumpEventQueue();
    final entries = await container
        .read(historyRepositoryProvider)
        .watch()
        .first;
    expect(entries.map((e) => e.guid), ['g']);
  });

  test('counts listening time for the statistics, even with no UI', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    final podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
    final episode = Episode(
      guid: 'g',
      title: 'E',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/g.mp3')),
    );
    await player.play(podcast, episode);
    for (var s = 5; s <= 20; s += 5) {
      player.emit(player.state.copyWith(position: Duration(seconds: s)));
      await pumpEventQueue();
    }
    await player.pause();
    await pumpEventQueue();
    final stats = await container
        .read(listeningStatsRepositoryProvider)
        .watch(StatsRange.all)
        .first;
    expect(stats.total.listened, const Duration(seconds: 20));
    expect(stats.podcasts.single.feedUrl, Uri.parse('https://x.test/f'));
  });

  test('a failing AudioService.init still yields the shared player', () async {
    final overrides = await boot(
      initService: (_) async => throw StateError('no service'),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(created, 1, reason: 'the player is created once and reused');
    expect(container.read(episodePlayerProvider), same(player));
    expect(container.read(databaseProvider), same(db));
    expect(container.read(listeningProgressProvider), isNotNull);
    expect(() => container.read(audioHandlerProvider), throwsA(anything));
    expect(sessions, 1, reason: 'the session policy still applies');
  });

  test(
    'an AudioService.init that never answers still starts the app',
    () async {
      // On Android a background-refresh engine that attached first can leave
      // audio_service's configure unanswered; the app must not hang on it.
      final overrides = await boot(
        initService: (_) => Completer<EpisodeAudioHandler>().future,
        initTimeout: const Duration(milliseconds: 10),
      );
      final container = ProviderContainer(overrides: overrides);
      addTearDown(container.dispose);
      expect(container.read(episodePlayerProvider), same(player));
      expect(() => container.read(audioHandlerProvider), throwsA(anything));
      expect(sessions, 1, reason: 'the session policy still applies');
    },
  );

  test('a session setup that never answers still starts the app', () async {
    // The audio session's platform call is optional for the first frame: a
    // reply that never comes must not leave the app without a window.
    final overrides = await boot(
      initService: (builder) async => builder(),
      setUpSession: (_) => Completer<void>().future,
      initTimeout: const Duration(milliseconds: 10),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(container.read(audioHandlerProvider), isA<EpisodeAudioHandler>());
    expect(container.read(episodePlayerProvider), same(player));
  });

  test('a failing session setup keeps the handler and the player', () async {
    final overrides = await boot(
      initService: (builder) async => builder(),
      setUpSession: (_) async => throw StateError('no session'),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(container.read(audioHandlerProvider), isA<EpisodeAudioHandler>());
    expect(container.read(episodePlayerProvider), same(player));
  });

  test('the handler skips by the settings stored in the database', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    final handler = container.read(audioHandlerProvider);
    await container.read(playbackSettingsRepositoryProvider).setSkipForward(90);
    await pumpEventQueue();
    await player.play(
      Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P'),
      Episode(
        guid: 'g',
        title: 'E',
        enclosure: Enclosure(url: Uri.parse('https://x.test/e.mp3')),
        duration: const Duration(minutes: 30),
      ),
    );
    await handler.fastForward();
    expect(player.seekCalls, [const Duration(seconds: 90)]);
    expect(
      await container.read(playbackSettingsRepositoryProvider).watch().first,
      const PlaybackSettings(skipForward: 90),
    );
  });

  group('downloads', () {
    test('one manager, started once, shared with the player', () async {
      final container = ProviderContainer(
        overrides: await boot(initService: (builder) async => builder()),
      );
      addTearDown(container.dispose);
      await pumpEventQueue();
      final manager = container.read(downloadManagerProvider);
      expect(manager, isA<DriftDownloadManager>());
      // The player resolves My files first and asks the one download manager
      // for everything else.
      expect(playerFiles, isA<LocalFilesEpisodeFiles>());
      expect(downloader.started, 1);
    });

    test('they work without the system handler', () async {
      final container = ProviderContainer(
        overrides: await boot(
          initService: (_) async => throw StateError('no service'),
        ),
      );
      addTearDown(container.dispose);
      expect(playerFiles, isA<LocalFilesEpisodeFiles>());
    });

    test('a downloader that fails to start does not stop the app', () async {
      downloader.onStart = () async => throw StateError('no platform');
      final container = ProviderContainer(
        overrides: await boot(initService: (builder) async => builder()),
      );
      addTearDown(container.dispose);
      await pumpEventQueue();
      expect(container.read(episodePlayerProvider), same(player));
      expect(downloader.started, 1);
    });
  });

  group('played episodes keep their downloads', () {
    test('marking played through the app wiring deletes nothing', () async {
      final container = ProviderContainer(
        overrides: await boot(initService: (builder) async => builder()),
      );
      addTearDown(container.dispose);
      await pumpEventQueue();
      final manager =
          container.read(downloadManagerProvider) as DriftDownloadManager;
      final p = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
      final e = Episode(
        guid: 'g',
        title: 'g',
        enclosure: Enclosure(url: Uri.parse('https://x.test/g.mp3')),
      );
      await manager.enqueue(p, e);
      await downloader.complete(downloader.requests.single.taskId);
      await manager.idle;
      await player.play(p, e);
      await container
          .read(episodeStateRepositoryProvider)
          .markPlayed(p.feedUrl, 'g');
      await player.play(
        p,
        Episode(
          guid: 'other',
          title: 'o',
          enclosure: Enclosure(url: Uri.parse('https://x.test/o.mp3')),
        ),
      );
      await pumpEventQueue();
      await manager.idle;
      expect(
        (await manager.get(p.feedUrl, 'g'))!.status,
        DownloadStatus.downloaded,
      );
    });
  });

  group('queue', () {
    final alpha = contractAlpha;
    final bravo = contractBravo;

    Future<ProviderContainer> bootWithQueue({
      bool nextTrackControl = false,
      bool initOk = true,
    }) async {
      await subscribeAll(db, [alpha, bravo]);
      final overrides = await boot(
        initService: initOk
            ? (builder) async => builder()
            : (_) async => throw StateError('no service'),
        nextTrackControl: nextTrackControl,
        // Tests run as Android by default; these cases are about the queue.
        bookmarkControl: false,
        speedControl: false,
        queueInSession: false,
      );
      final container = ProviderContainer(overrides: overrides);
      addTearDown(container.dispose);
      return container;
    }

    List<String> played() => [for (final (_, e) in player.playCalls) e.guid];

    test('the queue lives in the bootstrap database', () async {
      final container = await bootWithQueue();
      final queue = container.read(queueRepositoryProvider);
      await queue.addLast(alpha, alpha.episodes.first);
      expect(await db.select(db.queueItems).get(), hasLength(1));
    });

    test('one advancer, shared by the app and the system handler', () async {
      final container = await bootWithQueue();
      final queue = container.read(queueRepositoryProvider);
      await queue.addLast(alpha, alpha.episodes[0]);
      await queue.addLast(alpha, alpha.episodes[1]);
      await queue.addLast(bravo, bravo.episodes[0]);
      await pumpEventQueue();
      expect(container.read(queueAdvancerProvider), isA<QueueAdvancer>());

      await player.play(bravo, bravo.episodes[1]);
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect(played(), ['b2', 'a1'], reason: 'exactly one advance');
      expect(await queue.watch().first, hasLength(2));
    });

    test('the advancer works without the system handler', () async {
      final container = await bootWithQueue(initOk: false);
      final queue = container.read(queueRepositoryProvider);
      await queue.addLast(alpha, alpha.episodes[0]);
      await player.play(bravo, bravo.episodes[1]);
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect(played(), ['b2', 'a1']);
    });

    test('the sleep timer is the one the advancer consults', () async {
      final container = await bootWithQueue();
      final queue = container.read(queueRepositoryProvider);
      await queue.addLast(alpha, alpha.episodes[0]);
      await player.play(bravo, bravo.episodes[1]);
      container.read(sleepTimerProvider).startAtEndOfEpisode();
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect(played(), ['b2']);
      expect(container.read(sleepTimerProvider).state, const SleepTimerOff());
    });

    test('the handler shows the next-track control only when asked', () async {
      final android = await bootWithQueue(nextTrackControl: true);
      await android
          .read(queueRepositoryProvider)
          .addLast(alpha, alpha.episodes[0]);
      await pumpEventQueue();
      await player.play(bravo, bravo.episodes[1]);
      await pumpEventQueue();
      expect(
        android.read(audioHandlerProvider).playbackState.value.controls,
        predicate<List<audio.MediaControl>>(
          (controls) => controls.any(
            (c) => c.customAction?.name == nextEpisodeActionName,
          ),
          'has the next-episode custom control',
        ),
      );
    });

    test(
      'the bookmark control saves a bookmark in the device database',
      () async {
        final overrides = await boot(
          initService: (builder) async => builder(),
          bookmarkControl: true,
          speedControl: false,
        );
        final container = ProviderContainer(overrides: overrides);
        addTearDown(container.dispose);
        await player.play(alpha, alpha.episodes[0]);
        player.emit(
          player.state.copyWith(position: const Duration(seconds: 75)),
        );
        await pumpEventQueue();
        final handler = container.read(audioHandlerProvider);
        expect(
          handler.playbackState.value.controls.last.customAction?.name,
          bookmarkActionName,
        );
        await handler.customAction(bookmarkActionName);
        final saved = await container
            .read(bookmarkRepositoryProvider)
            .watchAll()
            .first;
        expect(saved.single.guid, alpha.episodes[0].guid);
        expect(saved.single.position, const Duration(seconds: 75));
        expect(saved.single.note, '');
        expect((await db.select(db.bookmarks).get()), hasLength(1));
      },
    );

    test('the speed control and the session queue are on when asked', () async {
      final overrides = await boot(
        initService: (builder) async => builder(),
        speedControl: true,
        queueInSession: true,
      );
      final container = ProviderContainer(overrides: overrides);
      addTearDown(container.dispose);
      await player.play(alpha, alpha.episodes[0]);
      await pumpEventQueue();
      final handler = container.read(audioHandlerProvider);
      expect(
        handler.playbackState.value.controls.last.customAction?.name,
        speedActionName,
      );
      expect(handler.playbackState.value.androidCompactActionIndices, [
        0,
        1,
        2,
      ]);
      expect(
        handler.playbackState.value.systemActions,
        contains(audio.MediaAction.skipToQueueItem),
      );
    });

    test(
      'without the flags (iOS) there is no speed control or queue',
      () async {
        final container = await bootWithQueue();
        await player.play(bravo, bravo.episodes[1]);
        await pumpEventQueue();
        final handler = container.read(audioHandlerProvider);
        expect(
          handler.playbackState.value.controls.any(
            (c) => c.customAction?.name == speedActionName,
          ),
          isFalse,
        );
        expect(
          handler.playbackState.value.systemActions,
          isNot(contains(audio.MediaAction.skipToQueueItem)),
        );
        expect(handler.queue.value, isEmpty);
      },
    );

    test(
      'without bookmarkControl (iOS) there is no bookmark control',
      () async {
        final container = await bootWithQueue();
        await player.play(bravo, bravo.episodes[1]);
        await pumpEventQueue();
        expect(
          container
              .read(audioHandlerProvider)
              .playbackState
              .value
              .controls
              .any((c) => c.customAction?.name == bookmarkActionName),
          isFalse,
        );
      },
    );

    test('and not for the default (iOS) controls', () async {
      final container = await bootWithQueue(nextTrackControl: false);
      await container
          .read(queueRepositoryProvider)
          .addLast(alpha, alpha.episodes[0]);
      await pumpEventQueue();
      await player.play(bravo, bravo.episodes[1]);
      await pumpEventQueue();
      expect(
        container.read(audioHandlerProvider).playbackState.value.controls,
        [skipBackControl, audio.MediaControl.pause, skipForwardControl],
      );
    });

    test('headset next follows the stored mode', () async {
      final container = await bootWithQueue();
      final handler = container.read(audioHandlerProvider);
      final queue = container.read(queueRepositoryProvider);
      await queue.addLast(alpha, alpha.episodes[0]);
      await container
          .read(playbackSettingsRepositoryProvider)
          .setHeadsetButtons(HeadsetButtonsMode.episode);
      await player.play(bravo, bravo.episodes[1]);
      await pumpEventQueue();
      await handler.click(audio.MediaButton.next);
      expect(played(), ['b2', 'a1']);
      expect(await queue.watch().first, isEmpty);
    });
  });

  testWidgets('the app builds after a failed init', (tester) async {
    // Real async: the downloads start in the background and use the database.
    final overrides = (await tester.runAsync(() async {
      // Not a first run: the welcome would otherwise show over Home.
      await SettingsWelcomeRepository(db).markSeen();
      // Nor an update: what's new would otherwise ask the real database.
      await SettingsWhatsNewRepository(db).record(appBuild);
      return boot(initService: (_) async => throw StateError('no service'));
    }))!;
    await tester.pumpWidget(
      ProviderScope(
        // The bootstrap database is real; keep the screen off it.
        overrides: [
          ...overrides,
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          playbackSettingsRepositoryProvider.overrideWithValue(
            FakePlaybackSettingsRepository(),
          ),
          folderRepositoryProvider.overrideWithValue(FakeFolderRepository()),
          autoDownloaderProvider.overrideWithValue(FakeAutoDownloader()),
          // The real controller reads its last refresh time from the real
          // database, a query that never completes in fake async.
          refreshStampStoreProvider.overrideWithValue(FakeRefreshStampStore()),
          // Home with no subscriptions suggests trending podcasts: the
          // directory's cache is a database read here.
          discoverRepositoryProvider.overrideWithValue(
            DiscoverRepository(
              api: FakeDiscoverApi(),
              cache: MemoryDiscoverCache(),
            ),
          ),
          // The real downloads stream (a live drift query) never settles in
          // fake async; the chapter saver is tested on its own.
          chapterDownloadsProvider.overrideWithValue(
            ChapterDownloads(
              downloads: FakeDownloadManager(),
              podcasts: FakePodcastRepository(),
              chapters: FakeEpisodeChapters(),
            ),
          ),
        ],
        child: const BlackholeCastApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BlackholeCastApp), findsOneWidget);
    // Home reads live drift queries of the real database: let them go before
    // the test ends (their cleanup runs on a timer).
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
