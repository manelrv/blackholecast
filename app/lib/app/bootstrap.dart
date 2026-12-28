import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';

import '../data/background/workmanager_refresh_scheduler.dart';
import '../data/chapters/chapters_service.dart';
import '../data/chapters/companion_http.dart';
import '../data/images/cover_cache_manager.dart';
import '../data/credentials/secure_credential_store.dart';
import '../data/database/app_database.dart';
import '../data/database/device_database.dart';
import '../data/network/connectivity_network_status.dart';
import '../data/network/platform_http_client.dart';
import '../data/database/drift_bookmark_repository.dart';
import '../data/database/drift_episode_state_repository.dart';
import '../data/database/drift_history_repository.dart';
import '../data/carplay/carplay_channel.dart';
import '../data/database/drift_browse_source.dart';
import '../data/database/drift_listening_stats_repository.dart';
import '../data/database/drift_playback_settings_repository.dart';
import '../data/database/drift_podcast_repository.dart';
import '../data/database/drift_podcast_playback_settings_repository.dart';
import '../data/database/drift_queue_repository.dart';
import '../data/database/settings_playback_effects.dart';
import '../data/downloads/background_downloader.dart';
import '../data/downloads/drift_download_manager.dart';
import '../data/feed/feed_fetcher.dart';
import '../data/local_files/drift_local_file_library.dart';
import '../data/local_files/local_files_episode_files.dart';
import '../data/player/android_effects.dart';
import '../data/player/audio_session_controller.dart';
import '../data/player/effect_routing_episode_player.dart';
import '../data/player/browse_media_items.dart'
    show browseLanguage, browseRootExtras;
import '../data/player/episode_audio_handler.dart';
import '../data/player/just_audio_engine.dart';
import '../data/player/just_audio_episode_player.dart';
import '../data/player/linux_audio.dart';
import '../data/player/listening_progress_tracker.dart';
import '../data/player/native_effects_engine.dart';
import '../data/player/session_activation.dart';
import '../data/player/streaming_load_configuration.dart';
import '../data/widget/widget_commands.dart';
import '../data/widget/widget_locale.dart';
import '../data/widget/widget_publisher.dart';
import '../domain/background_refresh.dart';
import '../domain/recent_errors.dart';
import '../domain/clip_player.dart';
import '../domain/continue_listening.dart';
import '../domain/chapter.dart' show EpisodeChapters;
import '../domain/download_manager.dart';
import '../domain/downloader.dart';
import '../domain/episode_player.dart';
import '../domain/episode_state_repository.dart';
import '../domain/listening_history_recorder.dart';
import '../domain/listening_stats_accumulator.dart';
import '../domain/playback_effects.dart';
import '../domain/podcast_effects.dart';
import '../domain/playback_settings.dart';
import '../domain/podcast_playback_settings.dart';
import '../domain/queue_advancer.dart';
import '../data/file_drop/method_channel_file_drop_source.dart';
import '../data/local_files/method_channel_watched_folder.dart';
import '../data/desktop/desktop_open_channel.dart';
import '../data/opml/incoming_opml_source.dart';
import '../data/share/incoming_share_source.dart';
import '../data/shortcuts/intents_shortcut_source.dart';
import '../data/shortcuts/quick_actions_platform.dart';
import '../data/window/method_channel_desktop_window.dart';
import '../data/window/method_channel_window_controls_source.dart';
import '../domain/sleep_timer.dart';
import '../state/first_run.dart';
import '../state/share_links.dart';
import '../state/watched_folder.dart';
import '../state/whats_new.dart';
import '../state/providers.dart';
import '../state/update_required.dart' show updateRequiredFlagProvider;
import '../state/radio.dart'
    show buildRadioBrowseSource, lastStationStoreProvider;
import '../data/radio/last_station_store.dart';
import 'app_info.dart';
import 'platform_services.dart';

/// The notification channel of the playback notification (Android).
const playbackChannelId = 'com.blackholecast.app.playback';

/// The skip intervals here are only the platform's own defaults for its
/// controls; the handler reads the live settings for every skip.
const _serviceConfig = AudioServiceConfig(
  androidNotificationChannelId: playbackChannelId,
  // An Android system string, not UI text: not localized.
  androidNotificationChannelName: 'Playback',
  androidNotificationOngoing: true,
  androidStopForegroundOnPause: true,
  androidNotificationIcon: 'mipmap/ic_launcher',
  // Android Auto (S2): content style hints and the search button.
  androidBrowsableRootExtras: browseRootExtras,
  rewindInterval: Duration(seconds: defaultSkipBack),
  fastForwardInterval: Duration(seconds: defaultSkipForward),
);

/// The production player. Interruptions belong to [AudioSessionController],
/// so just_audio's own handling is off.
///
/// On iOS (whose standard engine cannot process audio) the player routes
/// downloaded episodes to the native effects engine while silence trimming or
/// voice boost is on (listen-better); everything else, and every other
/// platform, plays on just_audio exactly as before.
EpisodePlayer _createPlayer(
  EpisodeStateRepository states,
  LocalEpisodeFiles localFiles,
  PodcastPlaybackSettingsRepository podcastSettings,
  EpisodeChapters chapters,
  PlaybackEffectsStore globalEffects,
  RecentErrorStore? recentErrors,
) {
  // The effects of the playing episode: its podcast's own, else the global
  // ones (the playback code tells it which podcast plays).
  final effects = PodcastEffects(
    global: globalEffects,
    settings: podcastSettings,
  );
  // Android: the standard engine applies the effects itself (ExoPlayer
  // silence skipping with levels, loudness enhancer), streamed or downloaded.
  final services = currentPlatformServices;
  // Linux: libmpv behind just_audio (no silence trimming or voice boost; the
  // effects are not offered there). Windows needs nothing here: its plugin
  // (`just_audio_windows`, Media Foundation) registers itself. Every other
  // platform is untouched.
  if (defaultTargetPlatform == TargetPlatform.linux) useLibmpvPlayback();
  final androidEffects = services.androidEffects
      ? JustAudioAndroidEffects()
      : null;
  // iOS only: the audio session is activated before every play.
  final activation = sessionActivation(defaultTargetPlatform, _activateSession);
  final audio =
      androidEffects?.player ??
      AudioPlayer(
        handleInterruptions: false,
        streamingLoadConfiguration:
            defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.android
            ? streamingLoadConfiguration
            : null,
        useProxyForRequestHeaders: useAudioProxyForHeaders(),
      );
  final core = JustAudioEpisodePlayer(
    audio: audio,
    engine: androidEffects == null
        ? (activation == null
              ? null
              : JustAudioEngine(audio: audio, activateSession: activation))
        : JustAudioEngine(
            audio: androidEffects.player,
            android: androidEffects,
            effects: effects,
          ),
    states: states,
    localFiles: localFiles,
    podcastSettings: podcastSettings,
    chapters: chapters,
    effectsFollower: effects,
    network: ConnectivityNetworkStatus(),
    recentErrors: recentErrors,
  );
  // iOS and macOS: downloaded episodes with effects on play on the native
  // engine; streamed ones stay on the core's engine.
  if (!services.nativeAudioEngine) return core;
  return EffectRoutingEpisodePlayer(
    core: core,
    effects: NativeEffectsEngine(
      channel: PigeonAudioEngineChannel(),
      effects: effects,
      activateSession: activation,
    ),
    effectsSource: effects,
    localFiles: localFiles,
    follower: effects,
  );
}

Future<EpisodeAudioHandler> _initService(
  EpisodeAudioHandler Function() builder,
) {
  // Linux: the media session is MPRIS, registered before the service starts.
  if (defaultTargetPlatform == TargetPlatform.linux) startMprisSession();
  return AudioService.init(builder: builder, config: _serviceConfig);
}

/// Configures the audio session for speech and applies the interruption
/// policy to [player] for the life of the app.
Future<void> _setUpSession(EpisodePlayer player) async {
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.speech());
  // Its stream subscriptions keep it reachable.
  AudioSessionController(
    player,
    interruptions: session.interruptionEventStream,
    becomingNoisy: session.becomingNoisyEventStream,
    mediaServicesWereReset: sessionResets(
      defaultTargetPlatform,
      () => AVAudioSession().mediaServicesWereResetStream,
    ),
    // The reset destroyed the session's state: configure it again, activate.
    reconfigure: () async {
      await session.configure(const AudioSessionConfiguration.speech());
      await session.setActive(true);
    },
    reloadPaused: player is ReloadsPaused
        ? (player as ReloadsPaused).reloadPaused
        : null,
  );
}

/// Activates the audio session (the engines call it before every play on
/// iOS).
Future<bool> _activateSession() async =>
    (await AudioSession.instance).setActive(true);

/// How long [bootstrapAudio] waits for `AudioService.init`, and again for the
/// audio session setup, before starting with foreground-only playback.
const audioServiceInitTimeout = Duration(seconds: 10);

/// Starts the platform side of background audio and returns the provider
/// overrides that share its objects with the widgets.
///
/// Opens the device database, builds the player, the progress tracker, the
/// sleep timer and the queue advancer (the single object that starts the next
/// queued episode, shared with the widgets), registers the [EpisodeAudioHandler] with `AudioService.init`, configures
/// the audio session for speech and wires its interruption policy. Needs the
/// Flutter bindings and the platform channels: call it from `main` (or an
/// integration test), never from widget tests.
///
/// If the audio service or the session cannot start, the app still runs with
/// foreground-only playback: the database, player and tracker created before
/// the failure are reused, and there is no handler override.
///
/// [nextTrackControl] adds a next-track control to the system controls while
/// the queue has episodes; by default only on Android (audio_service turns
/// every control into a system action, so on iOS it would also enable the lock
/// screen's next-track command next to the ±seconds buttons).
///
/// [bookmarkControl] adds the Bookmark control to the Android notification
/// (S4a); by default only on Android, for the same reason. Its action saves a
/// bookmark at the current position in the device database.
///
/// [speedControl] adds the Speed control (cycles the speed presets) to the
/// Android media session, and [queueInSession] exposes Up Next as its queue
/// (Android Auto's queue button); by default only on Android, for the same
/// reason (S6).
///
/// Also builds the download manager over [downloader] (the real
/// `background_downloader` by default), shares it with the player (downloaded
/// episodes play from their file) and starts it in the background: a failure
/// to start the transfer engine is only logged, the app runs without
/// downloads. The auto-downloader and the delete-after-listening service are
/// built from these shared objects by the providers (`DownloadAutomation`).
///
/// Also registers the periodic background refresh with [refreshScheduler]
/// (`workmanager` by default); a failure is only logged.
///
/// On Android and iOS also starts the [WidgetPublisher] that keeps the
/// home-screen widgets current (S2); [widgetSink] and [widgetArtwork] replace
/// the plugin and the artwork download in tests. On iOS the publisher also
/// sends the widget's words in the device language, and the widget buttons
/// (play/pause, skip forward) reach the player through [widgetCommands].
///
/// The parameters replace the platform pieces in tests.
Future<List<Override>> bootstrapAudio({
  AppDatabase? database,
  Downloader? downloader,
  EpisodePlayer Function(
    EpisodeStateRepository states,
    LocalEpisodeFiles localFiles,
    PodcastPlaybackSettingsRepository podcastSettings,
  )?
  createPlayer,
  Future<EpisodeAudioHandler> Function(EpisodeAudioHandler Function() builder)?
  initService,
  Future<void> Function(EpisodePlayer player)? setUpSession,
  bool? nextTrackControl,
  bool? bookmarkControl,
  bool? speedControl,
  bool? queueInSession,
  BackgroundRefreshScheduler? refreshScheduler,
  WidgetSink? widgetSink,
  WidgetArtwork? widgetArtwork,
  WidgetCommandSource? widgetCommands,
  Duration? initTimeout,
  http.Client Function()? createClient,
  MethodChannel? carPlayChannel,
  RecentErrorStore? recentErrors,
}) async {
  final db = database ?? openDeviceDatabase();
  // Shared with the widgets (T9): a 426 on the car's radio path blocks too.
  final updateRequired = ValueNotifier<bool>(false);
  // One OS-stack client for chapters, feeds and the widget artwork (the
  // three used one each); [createClient] replaces it in tests.
  final client = (createClient ?? createPlatformHttpClient)();
  // Read before the first frame, so the theme starts as stored.
  final appearance = await SettingsAppearanceRepository.load(db);
  final themeChoice = await SettingsThemeChoiceRepository.load(db);
  final libraryPreferences = await SettingsLibraryPreferences.load(db);
  final screenPreferences = await SettingsScreenPreferences.load(db);
  final effects = await SettingsPlaybackEffects.load(db);
  final settings = DriftPlaybackSettingsRepository(db);
  final downloads = DriftDownloadManager(
    db,
    downloader ?? BackgroundDownloader(),
    settings,
    userAgent: userAgent,
  );
  // Shared by the player and the widgets (one in-memory cache).
  final chapters = ChaptersService(
    http: CompanionHttp(client: client, userAgent: userAgent),
    store: downloads,
    localFiles: downloads,
    credentials: const SecureCredentialStore(),
  );
  final states = DriftEpisodeStateRepository(db);
  final podcastSettings = DriftPodcastPlaybackSettingsRepository(db);
  // The player resolves a file of My files (I42) before the downloads.
  final localFiles = DriftLocalFileLibrary(
    db,
    transcripts: openGeneratedTranscriptStore(),
  );
  final playable = LocalFilesEpisodeFiles(localFiles, downloads);
  final player = createPlayer != null
      ? createPlayer(states, playable, podcastSettings)
      : _createPlayer(
          states,
          playable,
          podcastSettings,
          chapters,
          effects,
          recentErrors,
        );
  // Highlight clips are previews: the three observers ignore the player while
  // one plays.
  final clips = ClipController(player, states: () => states);
  final tracker = ListeningProgressTracker(player, states, clips: clips);
  final history = DriftHistoryRepository(db);
  final historyRecorder = ListeningHistoryRecorder(
    player,
    history,
    clips: clips,
  );
  final stats = DriftListeningStatsRepository(db);
  final statsAccumulator = ListeningStatsAccumulator(
    player,
    stats,
    clips: clips,
  );
  final queue = DriftQueueRepository(db);
  final bookmarks = DriftBookmarkRepository(db);
  final podcasts = DriftPodcastRepository(
    db,
    FeedFetcher(client: client, userAgent: userAgent),
  );
  final sleepTimer = SleepTimer(
    player,
    flush: tracker.flush,
    settings: settings,
  );
  final advancer = QueueAdvancer(
    player: player,
    queue: queue,
    settings: settings,
    sleepTimer: sleepTimer,
    // Read only (continue with the podcast): it never fetches or writes, so it
    // needs no downloads or credentials, and it shares the database.
    podcasts: () => podcasts,
    states: () => states,
    // Read only, for a Previous right after a cold start.
    history: () => history,
    // A restart by Previous keeps the saved position for a while.
    holdPosition: tracker.holdPosition,
  );

  WidgetPublisher? widgetPublisher;
  // Its stream subscriptions keep it reachable for the life of the app.
  if (widgetSink != null || currentPlatformServices.homeWidget) {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    widgetPublisher = WidgetPublisher(
      player: player,
      queue: queue.watch(),
      skipForward: settings.watch().map((s) => s.skipForward).distinct(),
      labels: ios ? deviceWidgetLabels() : null,
      // The iOS widget animates by itself between reloads.
      progressReloadInterval: ios ? const Duration(minutes: 2) : null,
      sink: widgetSink ?? const HomeWidgetSink(),
      artwork:
          widgetArtwork ??
          FileWidgetArtwork(
            client: client,
            userAgent: userAgent,
            // The widget extension reads the file: it lives in the App Group.
            directory: ios ? appGroupDirectory : null,
          ),
    );
    // A widget is added from the launcher: look for it when the app returns.
    final publisher = widgetPublisher;
    AppLifecycleListener(onResume: publisher.onAppResumed);
  }

  // Lazy: opening the cache needs the platform's folders, and only a cover
  // lookup or a cover on screen needs it.
  late final coverCache = CoverCacheManager();
  final lastStationStore = SettingsLastStationStore(db);
  EpisodeAudioHandler? handler;
  try {
    EpisodeAudioHandler build() => EpisodeAudioHandler(
      player,
      flush: tracker.flush,
      settings: settings,
      queue: advancer,
      nextTrackControl:
          nextTrackControl ?? defaultTargetPlatform == TargetPlatform.android,
      bookmarkControl:
          bookmarkControl ?? defaultTargetPlatform == TargetPlatform.android,
      speedControl:
          speedControl ?? defaultTargetPlatform == TargetPlatform.android,
      queueInSession:
          queueInSession ?? defaultTargetPlatform == TargetPlatform.android,
      onBookmark: () async {
        await bookmarkNow(player, bookmarks);
      },
      // The lock screen shows the cached cover: its own fetch fails offline.
      coverFile: (remote) => coverCache.cachedCoverUri(remote),
      // Android Auto browses the library from the same database (S2).
      browse: DriftBrowseSource(
        db: db,
        podcasts: podcasts,
        queue: queue,
        states: states,
      ),
      // Favourite and featured stations in the Library tab (D52).
      radio: buildRadioBrowseSource(
        db: db,
        client: client,
        language: () => browseLanguage(PlatformDispatcher.instance.locale),
        updateRequired: updateRequired,
      ),
      // The recent root offers the station played last (I58).
      lastStation: lastStationStore,
    );
    // Bounded: on Android a background-refresh engine that attached first
    // can leave audio_service's `configure` unanswered, and the app must
    // still start (foreground-only playback for that launch).
    handler = await (initService ?? _initService)(build)
        .timeout(initTimeout ?? audioServiceInitTimeout);
  } catch (e) {
    debugPrint('Background audio unavailable (${e.runtimeType}).');
  }
  // CarPlay (iOS): its native templates browse and play through the handler.
  if (handler != null &&
      (carPlayChannel != null || currentPlatformServices.carPlay)) {
    CarPlayChannel(
      handler,
      channel: carPlayChannel ?? const MethodChannel('blackholecast/carplay'),
      settings: settings,
      // Stored thumbnails only: a miss never waits for a download here.
      coverFile: (remote) => coverCache.cachedCoverUri(remote, fetch: false),
    );
  }
  // The widget buttons (iOS 17+): an App Intent in this process sends them.
  if (widgetCommands != null || currentPlatformServices.appIntents) {
    final runner = WidgetCommandRunner(
      player: player,
      skipForward: () async {
        final h = handler;
        if (h != null) return h.fastForward();
        final state = player.state;
        final s = await settings.watch().first;
        await player.seek(
          skipBy(state.position, s.skipForwardDuration, state.duration),
        );
      },
      resumeLast: () async {
        // What the Resume shortcut plays: the first Continue listening item.
        final items = continueListening(
          await states.watchStarted().first,
          await podcasts.watchSubscriptions().first,
          localFiles: await localFiles.watchAll().first,
        );
        if (items.isEmpty) return false;
        await advancer.playNow(items.first.podcast, items.first.episode);
        return true;
      },
    );
    (widgetCommands ?? MethodChannelWidgetCommandSource()).listen((c) async {
      await runner.run(c);
      // The intent ends when this does; WidgetKit then reloads the widget.
      await widgetPublisher?.settled();
    });
  }
  try {
    // Bounded like the service: a platform call that never answers must not
    // keep the first frame waiting for an optional policy.
    await (setUpSession ?? _setUpSession)(player)
        .timeout(initTimeout ?? audioServiceInitTimeout);
  } catch (e) {
    debugPrint('Audio session setup failed (${e.runtimeType}).');
  }

  // Copies left by an import or a delete that was interrupted.
  unawaited(
    localFiles.removeStrays().catchError((Object e) {
      debugPrint('My files cleanup failed (${e.runtimeType}).');
    }),
  );
  unawaited(
    downloads.start().catchError((Object e) {
      debugPrint('Downloads unavailable (${e.runtimeType}).');
    }),
  );

  // Background refresh (S8): a failure only means no refresh while the app is
  // closed.
  // Not on platforms without a background-task API (macOS): workmanager has
  // no usable implementation there.
  if (refreshScheduler != null || currentPlatformServices.backgroundRefresh) {
    unawaited(
      (refreshScheduler ?? WorkmanagerRefreshScheduler())
          .ensureScheduled()
          .catchError((Object e) {
            debugPrint('Background refresh unavailable (${e.runtimeType}).');
          }),
    );
  }

  // Windows and Linux: files and links arrive as command-line arguments.
  final desktopOpen = currentPlatformServices.launchArguments
      ? DesktopOpenChannel()
      : null;
  return [
    updateRequiredFlagProvider.overrideWithValue(updateRequired),
    databaseProvider.overrideWithValue(db),
    coverCacheManagerProvider.overrideWith((ref) => coverCache),
    appearanceRepositoryProvider.overrideWithValue(appearance),
    themeChoiceRepositoryProvider.overrideWithValue(themeChoice),
    libraryPreferencesRepositoryProvider.overrideWithValue(libraryPreferences),
    screenPreferencesRepositoryProvider.overrideWithValue(screenPreferences),
    welcomeRepositoryProvider.overrideWithValue(SettingsWelcomeRepository(db)),
    whatsNewRepositoryProvider.overrideWithValue(
      SettingsWhatsNewRepository(db),
    ),
    lastStationStoreProvider.overrideWithValue(lastStationStore),
    playbackEffectsStoreProvider.overrideWithValue(effects),
    downloadManagerProvider.overrideWithValue(downloads),
    localFileLibraryProvider.overrideWithValue(localFiles),
    episodeChaptersProvider.overrideWithValue(chapters),
    episodeStateRepositoryProvider.overrideWithValue(states),
    episodePlayerProvider.overrideWithValue(player),
    if (recentErrors != null)
      recentErrorStoreProvider.overrideWithValue(recentErrors),
    clipControllerProvider.overrideWithValue(clips),
    listeningProgressProvider.overrideWithValue(tracker),
    historyRepositoryProvider.overrideWithValue(history),
    listeningHistoryRecorderProvider.overrideWithValue(historyRecorder),
    listeningStatsRepositoryProvider.overrideWithValue(stats),
    listeningStatsAccumulatorProvider.overrideWithValue(statsAccumulator),
    queueRepositoryProvider.overrideWithValue(queue),
    bookmarkRepositoryProvider.overrideWithValue(bookmarks),
    // Not overrideWithValue: that never disposes it, and a timer disposed
    // mid-fade is what puts the volume back at 100 %.
    sleepTimerProvider.overrideWith((ref) {
      ref.onDispose(sleepTimer.dispose);
      return sleepTimer;
    }),
    queueAdvancerProvider.overrideWithValue(advancer),
    if (currentPlatformServices.quickActions)
      shortcutPlatformProvider.overrideWithValue(
        QuickActionsShortcutPlatform(),
      ),
    if (currentPlatformServices.appIntents)
      intentsShortcutSourceProvider.overrideWithValue(
        MethodChannelIntentsShortcutSource(),
      ),
    if (currentPlatformServices.windowControls)
      windowControlsSourceProvider.overrideWithValue(
        MethodChannelWindowControlsSource(),
      ),
    if (currentPlatformServices.desktopWindow)
      desktopWindowProvider.overrideWithValue(MethodChannelDesktopWindow()),
    if (currentPlatformServices.openedFiles)
      incomingOpmlSourceProvider.overrideWithValue(
        desktopOpen?.opml ?? MethodChannelIncomingOpmlSource(),
      ),
    if (currentPlatformServices.shareLinks)
      incomingShareSourceProvider.overrideWithValue(
        desktopOpen?.share ?? MethodChannelIncomingShareSource(),
      ),
    if (currentPlatformServices.fileDrop)
      fileDropSourceProvider.overrideWithValue(
        MethodChannelFileDropSource(
          keepDropBoundaries: currentPlatformServices.launchArguments,
        ),
      ),
    if (currentPlatformServices.watchedFolder)
      watchedFolderPlatformProvider.overrideWithValue(
        MethodChannelWatchedFolder(),
      ),
    if (handler != null) audioHandlerProvider.overrideWithValue(handler),
  ];
}
