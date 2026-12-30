import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/auto_downloader.dart';
import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/domain/background_refresh.dart';
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discovery.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/data/local_files/import_folder_store.dart';
import 'package:blackholecast/data/local_files/my_files_view_store.dart';
import 'package:blackholecast/domain/library_view.dart';
import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete_service.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/podcast_download_settings.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/appearance_mode.dart';
import 'package:blackholecast/domain/recent_searches.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/domain/transcription_speed.dart';
import 'package:blackholecast/domain/watched_folder.dart';
import 'package:blackholecast/state/watched_folder.dart';
import 'package:blackholecast/state/auto_transcription.dart';
import 'package:blackholecast/data/radio/radio_api.dart';
import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/data/radio/radio_country_store.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/state/announcements.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/my_files_auto_delete.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:blackholecast/state/share.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/ui/shell/app_shell.dart'
    show ShellTab, shellTabIcons;

export 'package:blackholecast/ui/shell/app_shell.dart' show ShellTab;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_announcements.dart';
import 'fake_appearance_repository.dart';
import 'fake_auto_downloader.dart';
import 'fake_auto_transcription_support.dart';
import 'fake_bookmark_repository.dart';
import 'fake_cover_cache_manager.dart';
import 'fake_credential_store.dart';
import 'fake_opml_files.dart' show FakeFileSharer;
import 'fake_share_api.dart';
import 'fake_discover.dart';
import 'fake_discovery_repository.dart';
import 'fake_download_manager.dart';
import 'fake_model_manager.dart';
import 'fake_transcription_jobs.dart';
import 'fake_folder_repository.dart';
import 'fake_history_repository.dart';
import 'fake_listening_stats_repository.dart';
import 'fake_local_files.dart';
import 'fake_watched_folder.dart';
import 'fake_refresh_stamp_store.dart';
import 'fake_episode_chapters.dart';
import 'fake_episode_player.dart';
import 'fake_episode_transcripts.dart';
import 'fake_episode_state_repository.dart';
import 'fake_playback_settings_repository.dart';
import 'fake_network_status.dart';
import 'fake_new_episode_notifier.dart';
import 'fake_podcast_download_settings_repository.dart';
import 'fake_podcast_playback_settings_repository.dart';
import 'fake_queue_repository.dart';
import 'fake_radio.dart';
import 'fake_recent_searches_repository.dart';
import 'fake_transcript_preferences.dart';
import 'fake_search_repository.dart';
import 'fake_search_service.dart';
import 'fake_smart_list_repository.dart';
import 'fake_sync_controller.dart';
import 'fake_transcription_speed_store.dart';

Future<void> pumpApp(
  WidgetTester tester,
  PodcastRepository repository, {
  String locale = 'en',
  ShellTab tab = ShellTab.library,
  // false: leave the tab the app starts on alone, as a launch does. The final
  // tap on [tab] is a user action: on the tab that is already selected it
  // pops that tab's routes.
  bool selectTab = true,
  void Function(Podcast, Episode)? onEpisodeTap,
  EpisodePlayer? player,
  EpisodeStateRepository? episodeStates,
  PlaybackSettingsRepository? settings,
  QueueRepository? queue,
  DownloadManager? downloads,
  EpisodeChapters? chapters,
  EpisodeTranscripts? transcripts,
  TranscriptPreferences? transcriptPreferences,
  NetworkStatus? network,
  ModelManager? modelManager,
  TranscriptionModelPreferences? modelPreferences,
  TranscriptionJobs? jobs,
  TranscriptionSpeedStore? speedStore,
  NewEpisodeNotifier? notifier,
  AutoDownloader? autoDownloader,
  PodcastDownloadSettingsRepository? downloadSettings,
  PodcastPlaybackSettingsRepository? podcastPlayback,
  FakeSyncController? sync,
  RecentSearchesRepository? recentSearches,
  AppearanceRepository? appearance,
  SmartListRepository? smartLists,
  BookmarkRepository? bookmarks,
  FolderRepository? folders,
  HistoryRepository? history,
  ListeningStatsRepository? stats,
  CoverCacheManager? coverCache,
  DiscoveryRepository? discovery,
  // The directory behind Discover and its cache: empty and in memory unless
  // a test brings its own, so no test reaches the network or the database.
  DiscoverRepository? discover,
  SearchService? searchService,
  // Live radio: no stations, no favourites, the device in Spain and no wait
  // before a search, unless a test brings its own.
  RadioApi? radioApi,
  RadioFavouritesRepository? radioFavourites,
  RadioCountryStore? radioCountryStore,
  LibrarySectionStore? librarySectionStore,
  LastStationStore? lastStationStore,
  // My files: empty, in memory, a picker that cancels, unless a test brings
  // its own.
  LocalFileLibrary? localFiles,
  LocalFilePicker? localFilePicker,
  MyFilesViewStore? myFilesViewStore,
  ImportFolderStore? importFolderStore,
  AutoDeleteStore? autoDeleteStore,
  DateTime Function()? autoDeleteClock,
  // The Android watched folder (T7): no folder access (unavailable) and an
  // empty store, unless a test brings its own.
  WatchedFolderPlatform? watchedFolderPlatform,
  WatchedFolderStore? watchedFolderStore,
  String? deviceRegion = 'ES',
  // The synced transcript ledger, the "server transcript quota is full" flag,
  // the sync stamp of the podcast settings and the Mac's general setting:
  // database reads in production, so never real here.
  List<GeneratedTranscriptEntry> generatedTranscripts = const [],
  bool transcriptQuotaFull = false,
  DateTime? podcastAutoStamp,
  DateTime? macSeen,
  AutoTranscriptionPreferences? autoTranscriptionPreferences,
  List<Override> overrides = const [],
}) async {
  // The shell's bottom bar (and the mini player) take height the screens used
  // to have: keep the default test window usable (a phone width, so the
  // compact layout) unless a test chose a size.
  final view = tester.view;
  if (view.physicalSize / view.devicePixelRatio == const Size(800, 600)) {
    view.physicalSize = const Size(599, 1300) * view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        coverCacheManagerProvider.overrideWithValue(
          coverCache ?? FakeCoverCacheManager(),
        ),
        podcastRepositoryProvider.overrideWithValue(repository),
        episodePlayerProvider.overrideWithValue(player ?? FakeEpisodePlayer()),
        episodeStateRepositoryProvider.overrideWithValue(
          episodeStates ?? FakeEpisodeStateRepository(),
        ),
        playbackSettingsRepositoryProvider.overrideWithValue(
          settings ?? FakePlaybackSettingsRepository(),
        ),
        queueRepositoryProvider.overrideWithValue(
          queue ?? FakeQueueRepository(),
        ),
        downloadManagerProvider.overrideWithValue(
          downloads ?? FakeDownloadManager(),
        ),
        episodeChaptersProvider.overrideWithValue(
          chapters ?? FakeEpisodeChapters(),
        ),
        episodeTranscriptsProvider.overrideWithValue(
          transcripts ?? FakeEpisodeTranscripts(),
        ),
        transcriptPreferencesProvider.overrideWithValue(
          transcriptPreferences ?? FakeTranscriptPreferences(),
        ),
        networkStatusProvider.overrideWithValue(network ?? FakeNetworkStatus()),
        transcriptionModelManagerProvider.overrideWithValue(
          modelManager ?? FakeModelManager(),
        ),
        transcriptionJobsProvider.overrideWithValue(
          jobs ?? FakeTranscriptionJobs(),
        ),
        transcriptionSpeedStoreProvider.overrideWithValue(
          speedStore ?? FakeTranscriptionSpeedStore(),
        ),
        transcriptionModelPreferencesProvider.overrideWithValue(
          modelPreferences ?? FakeTranscriptionModelPreferences(),
        ),
        newEpisodeNotifierProvider.overrideWithValue(
          notifier ?? FakeNewEpisodeNotifier(),
        ),
        autoDownloaderProvider.overrideWithValue(
          autoDownloader ?? FakeAutoDownloader(),
        ),
        podcastDownloadSettingsRepositoryProvider.overrideWithValue(
          downloadSettings ?? FakePodcastDownloadSettingsRepository(),
        ),
        podcastPlaybackSettingsRepositoryProvider.overrideWithValue(
          podcastPlayback ?? FakePodcastPlaybackSettingsRepository(),
        ),
        syncControllerProvider.overrideWithValue(sync ?? FakeSyncController()),
        recentSearchesRepositoryProvider.overrideWithValue(
          recentSearches ?? FakeRecentSearchesRepository(),
        ),
        appearanceRepositoryProvider.overrideWithValue(
          appearance ?? FakeAppearanceRepository(),
        ),
        smartListRepositoryProvider.overrideWithValue(
          smartLists ?? FakeSmartListRepository(),
        ),
        bookmarkRepositoryProvider.overrideWithValue(
          bookmarks ?? FakeBookmarkRepository(),
        ),
        discoveryRepositoryProvider.overrideWithValue(
          discovery ?? FakeDiscoveryRepository(),
        ),
        discoverRepositoryProvider.overrideWithValue(
          discover ??
              DiscoverRepository(
                api: FakeDiscoverApi(),
                cache: MemoryDiscoverCache(),
              ),
        ),
        folderRepositoryProvider.overrideWithValue(
          folders ?? FakeFolderRepository(),
        ),
        historyRepositoryProvider.overrideWithValue(
          history ?? FakeHistoryRepository(),
        ),
        listeningStatsRepositoryProvider.overrideWithValue(
          stats ?? FakeListeningStatsRepository(),
        ),
        // The directory search: empty unless a test brings its own in
        // `overrides`, so the abandoned feed lookup of an old fixture podcast
        // never reaches the network.
        if (!overrides.any((o) => o.origin == searchRepositoryProvider))
          searchRepositoryProvider.overrideWithValue(FakeSearchRepository()),
        // Discover only (the repository a test overrides) unless the test
        // brings a service with local groups.
        searchServiceProvider.overrideWith(
          (ref) =>
              searchService ??
              FakeSearchService(directory: ref.watch(searchRepositoryProvider)),
        ),
        radioApiProvider.overrideWithValue(radioApi ?? FakeRadioApi()),
        radioFavouritesRepositoryProvider.overrideWithValue(
          radioFavourites ?? FakeRadioFavouritesRepository(),
        ),
        radioCountryStoreProvider.overrideWithValue(
          radioCountryStore ?? MemoryRadioCountryStore(),
        ),
        librarySectionStoreProvider.overrideWithValue(
          librarySectionStore ?? MemoryLibrarySectionStore(),
        ),
        localFileLibraryProvider.overrideWithValue(
          localFiles ?? FakeLocalFileLibrary(),
        ),
        localFilePickerProvider.overrideWithValue(
          localFilePicker ?? FakeLocalFilePicker(),
        ),
        myFilesViewStoreProvider.overrideWithValue(
          myFilesViewStore ?? MemoryMyFilesViewStore(),
        ),
        importFolderStoreProvider.overrideWithValue(
          importFolderStore ?? MemoryImportFolderStore(),
        ),
        autoDeleteStoreProvider.overrideWithValue(
          autoDeleteStore ?? MemoryAutoDeleteStore(),
        ),
        if (autoDeleteClock != null)
          autoDeleteClockProvider.overrideWithValue(autoDeleteClock),
        watchedFolderPlatformProvider.overrideWithValue(
          watchedFolderPlatform ?? FakeWatchedFolderPlatform(available: false),
        ),
        watchedFolderStoreProvider.overrideWithValue(
          watchedFolderStore ?? MemoryWatchedFolderStore(),
        ),
        lastStationStoreProvider.overrideWithValue(
          lastStationStore ?? MemoryLastStationStore(),
        ),
        // No server and no database: announcements fetch nothing unless a
        // test brings its own api in `overrides`.
        if (!overrides.any((o) => o.origin == announcementsStoreProvider))
          announcementsStoreProvider.overrideWithValue(
            MemoryAnnouncementsStore(),
          ),
        deviceRegionProvider.overrideWithValue(deviceRegion),
        radioSearchDebounceProvider.overrideWithValue(Duration.zero),
        // The synced transcript ledger and the quota flag are database reads:
        // none here unless a test brings its own.
        generatedTranscriptEntriesProvider.overrideWith(
          (ref) => Stream.value(generatedTranscripts),
        ),
        podcastAutoTranscribeStampProvider.overrideWith(
          (ref, feed) => Stream.value(podcastAutoStamp),
        ),
        transcriptQuotaFullProvider.overrideWith(
          (ref) => Stream.value(transcriptQuotaFull),
        ),
        autoTranscriptionPreferencesProvider.overrideWithValue(
          autoTranscriptionPreferences ?? FakeAutoTranscriptionPreferences(),
        ),
        // A database read in production: no desktop seen unless a test says
        // (`macSeen`, or an override).
        macLastSeenProvider.overrideWithValue(macSeen),
        desktopSignsLoadedProvider.overrideWith((ref) async {}),
        // Most screen tests open a podcast from the Library's cover grid (the
        // Folders view). The default without a stored choice and without
        // folders is All, so they pin Folders here; the default itself is
        // tested in all_podcasts_test.dart, which overrides this.
        if (!overrides.any(
          (o) => o.origin == libraryPreferencesRepositoryProvider,
        ))
          libraryPreferencesRepositoryProvider.overrideWithValue(
            InMemoryLibraryPreferences(
              const LibraryPreferences(view: LibraryView.folders),
            ),
          ),
        // Sharing: no network, no keychain and no system share sheet unless a
        // test brings its own.
        if (!overrides.any((o) => o.origin == shareApiProvider))
          shareApiProvider.overrideWithValue(FakeShareApi()),
        if (!overrides.any((o) => o.origin == credentialStoreProvider))
          credentialStoreProvider.overrideWithValue(FakeCredentialStore()),
        if (!overrides.any((o) => o.origin == fileSharerProvider))
          fileSharerProvider.overrideWithValue(FakeFileSharer()),
        // The real refresh controller keeps the time of its last refresh in
        // the settings table: in memory here, never the device database.
        if (!overrides.any((o) => o.origin == refreshStampStoreProvider))
          refreshStampStoreProvider.overrideWithValue(FakeRefreshStampStore()),
        ...overrides,
        if (onEpisodeTap != null)
          episodeTapProvider.overrideWithValue(onEpisodeTap),
      ],
      child: BlackholeCastApp(locale: Locale(locale)),
    ),
  );
  await tester.pumpAndSettle();
  if (selectTab && tab != ShellTab.home) await openTab(tester, tab);
}

Podcast podcastOf(
  String title, {
  String? author,
  String? description,
  Uri? imageUrl,
  PodcastType type = PodcastType.episodic,
  List<Episode> episodes = const [],
}) => Podcast(
  feedUrl: Uri.parse('https://example.com/${title.toLowerCase()}.xml'),
  title: title,
  author: author,
  description: description,
  imageUrl: imageUrl,
  type: type,
  episodes: episodes,
);

Episode episodeOf(
  String title, {
  DateTime? publishedAt,
  Duration? duration,
  int? season,
  double? number,
  String? numberDisplay,
  Uri? imageUrl,
}) => Episode(
  guid: title,
  title: title,
  imageUrl: imageUrl,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$title.mp3')),
  publishedAt: publishedAt,
  duration: duration,
  season: season,
  number: number,
  numberDisplay: numberDisplay,
);

/// Shows a tab of the navigation shell (Home, Library, Up Next, Search, You).
Future<void> openTab(WidgetTester tester, ShellTab tab) async {
  final Finder target;
  if (find.byType(NavigationRail).evaluate().isNotEmpty) {
    // The rail's destinations are data, not widgets: find them by icon.
    target = find.descendant(
      of: find.byType(NavigationRail),
      matching: find.byWidgetPredicate((w) {
        final icons = shellTabIcons[tab.index];
        return w is Icon && (w.icon == icons.$1 || w.icon == icons.$2);
      }),
    );
  } else if (find
      .byKey(ValueKey('sidebar-nav-${tab.name}'))
      .evaluate()
      .isNotEmpty) {
    target = find.byKey(ValueKey('sidebar-nav-${tab.name}'));
  } else {
    target = find.byType(NavigationDestination).at(tab.index);
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// Opens an entry of the You tab (Account, Settings, About) by its localized
/// title.
Future<void> openYouEntry(WidgetTester tester, String title) async {
  await openTab(tester, ShellTab.you);
  final entry = find.widgetWithText(ListTile, title);
  // The You list is longer than a small screen (and builds its rows lazily).
  await tester.scrollUntilVisible(
    entry,
    100,
    scrollable: find
        .ancestor(
          of: find.byKey(const ValueKey('you-title')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pump();
  await tester.tap(entry);
  // Bounded: some screens (downloads) animate for as long as they are shown.
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Opens a tile of Home's "Your activity" (`history`, `downloads`, `bookmarks`
/// or `stats`).
Future<void> openHomeActivity(WidgetTester tester, String id) async {
  await openTab(tester, ShellTab.home);
  final tile = find.byKey(ValueKey('home-activity-$id'));
  await tester.scrollUntilVisible(
    tile,
    100,
    scrollable: find
        .ancestor(
          of: find.byKey(const ValueKey('home-title')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pump();
  await tester.tap(tile);
  // Bounded: some screens (downloads) animate for as long as they are shown.
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// A podcast's cover cell in the library grid (tap it to open the podcast),
/// for a podcast made with [podcastOf].
Finder libraryPodcast(String title) => find.byKey(
  ValueKey(Uri.parse('https://example.com/${title.toLowerCase()}.xml')),
);

/// Opens Settings from the You tab and then one of its [section]s (the
/// section list is what Settings shows on a narrow window).
Future<void> openSettingsSection(
  WidgetTester tester,
  String settingsTitle,
  SettingsSection section,
) async {
  await openYouEntry(tester, settingsTitle);
  final tile = find.byKey(ValueKey('settings-section-${section.name}'));
  // The list builds its rows lazily: a long one (a small screen) scrolls.
  await tester.scrollUntilVisible(
    tile,
    100,
    scrollable: find.descendant(
      of: find.byKey(const ValueKey('settings-section-list')),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(tile);
  await tester.pump();
  await tester.tap(tile);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}
