import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show Directory, FileSystemEntity, FileSystemEntityType, Platform;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        defaultTargetPlatform,
        kDebugMode,
        debugPrint,
        immutable,
        mapEquals,
        setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;

import '../app/app_info.dart';
import '../data/account/account_api.dart';
import '../data/app_storage.dart';
import '../data/network/platform_http_client.dart';
import '../data/network/ivoox_preview_probe.dart';
import '../data/url_launcher_mail_opener.dart';
import '../data/url_launcher_opener.dart';
import '../data/network/block_status_source.dart';
import '../data/account/auth_session.dart';
import '../data/account/device_name.dart';
import '../data/account/secure_account_token_store.dart';
import '../data/account/server_account_repository.dart';
import '../data/background/local_notifications_notifier.dart';
import '../data/chapters/chapters_service.dart';
import '../data/chapters/companion_http.dart';
import '../data/credentials/secure_credential_store.dart';
import '../data/feed/feed_fetcher.dart';
import '../data/feed/feed_page_finder.dart';
import '../data/export/archive_data_exporter.dart';
import '../data/export/archive_data_importer.dart';
import '../data/export/platform_data_archive_picker.dart';
import '../data/opml/opened_file_reader.dart';
import '../data/opml/platform_opml_files.dart';
import '../data/database/drift_search_service.dart';
import '../data/search/merged_search_repository.dart';
import '../data/search/itunes_search_repository.dart';
import '../data/search/server_search_repository.dart';
import '../data/sync/sync_engine.dart';
import '../data/database/transcript_search_index.dart';
import '../data/transcripts/generated_transcript_store.dart';
import '../data/transcripts/transcripts_service.dart';
import '../data/database/app_database.dart';
import '../data/database/device_database.dart';
import '../data/database/drift_episode_state_repository.dart';
import '../data/database/drift_history_repository.dart';
import '../data/database/drift_listening_stats_repository.dart';
import '../data/database/drift_playback_settings_repository.dart';
import '../data/database/drift_podcast_playback_settings_repository.dart';
import '../data/database/drift_podcast_download_settings_repository.dart';
import '../data/database/drift_podcast_repository.dart';
import '../data/database/drift_queue_repository.dart';
import '../data/database/drift_bookmark_repository.dart';
import '../data/database/drift_discovery_repository.dart';
import '../data/database/drift_generated_transcripts.dart';
import '../data/database/drift_folder_repository.dart';
import '../data/database/drift_radio_favourites_repository.dart';
import '../data/database/drift_smart_list_repository.dart';
import '../data/database/sync_keys.dart' show LocalSettings;
import '../data/downloads/background_downloader.dart';
import '../data/downloads/drift_auto_downloader.dart';
import '../data/downloads/drift_download_manager.dart';
import '../data/local_files/drift_local_file_library.dart';
import '../data/local_files/local_files_episode_files.dart';
import '../data/network/connectivity_network_status.dart';
import '../data/transcription/device_storage.dart';
import '../data/transcription/engine_transcription_jobs.dart';
import '../data/transcription/lifecycle_foreground.dart';
import '../data/transcription/platform_thermal_monitor.dart';
import '../data/transcription/whisper_transcription_engine.dart';
import '../data/transcription/http_model_manager.dart';
import '../data/transcription/model_preferences.dart';
import '../data/transcription/transcription_benchmark.dart';
import '../data/transcription/transcription_speed_store.dart';
import '../data/player/episode_audio_handler.dart';
import '../data/player/just_audio_episode_player.dart';
import '../data/player/listening_progress_tracker.dart';
import '../data/errors/file_recent_error_store.dart';
import '../domain/recent_errors.dart';
import '../domain/account_repository.dart';
import '../domain/account_token_store.dart';
import '../domain/auto_downloader.dart';
import '../domain/background_refresh.dart';
import '../domain/chapter.dart';
import '../domain/continue_listening.dart';
import '../domain/credential_store.dart';
import '../domain/data_export.dart';
import '../domain/data_import.dart';
import '../domain/delete_after_listening.dart';
import '../domain/download.dart';
import '../domain/download_manager.dart';
import '../domain/desktop_open.dart';
import '../domain/file_drop.dart';
import '../domain/downloader.dart';
import '../domain/local_files.dart';
import '../domain/clip_player.dart';
import '../domain/episode_player.dart';
import '../domain/episode_list.dart';
import '../domain/episode_state_repository.dart';
import '../data/images/cover_cache_manager.dart';
import 'cover_preloader.dart';
import '../domain/screen_preferences.dart';
import '../domain/external_link_opener.dart';
import '../domain/mail_link_opener.dart';
import '../domain/feed_refresh.dart';
import '../domain/library_view.dart';
import '../domain/listening_history_recorder.dart';
import '../domain/listening_stats_accumulator.dart';
import '../domain/playback_effects.dart';
import '../domain/network_status.dart';
import '../domain/opml_files.dart';
import '../domain/playback_settings.dart';
import '../domain/podcast_playback_settings.dart';
import '../domain/podcast.dart';
import '../domain/podcast_download_settings.dart';
import '../domain/podcast_repository.dart';
import '../app/platform_services.dart';
import '../domain/shortcuts.dart';
import '../domain/transcription_engine.dart';
import '../domain/transcription_jobs.dart';
import '../domain/transcription_model.dart';
import '../domain/transcription_speed.dart';
import '../domain/desktop_window.dart';
import '../domain/window_controls.dart';
import '../domain/queue_advancer.dart';
import '../domain/appearance_mode.dart';
import '../ui/theme/bhc_bundled_themes.dart';
import '../ui/theme/bhc_theme_file.dart';
import '../domain/recent_searches.dart';
import '../domain/queue_repository.dart';
import '../domain/radio_station.dart';
import '../domain/search_repository.dart';
import '../domain/search_service.dart';
import '../domain/sleep_timer.dart';
import '../domain/feed_submission.dart';
import '../domain/block_status.dart';
import '../domain/sync.dart';
import '../domain/generated_transcript_sync.dart';
import '../domain/transcript_index.dart';
import '../domain/transcript.dart';
import 'chapter_downloads.dart';
import 'feed_refresh_controller.dart';
import 'sync_controller.dart';
import 'update_required.dart';

final httpClientProvider = Provider<http.Client>((ref) {
  final client = createPlatformHttpClient();
  ref.onDispose(() => closeQuietly(client));
  return client;
});

/// Whether a block of the server (LaLiga, S3 of
/// `odd/tasks/laliga-block-notice.md`) is known; asked only after the server
/// was unreachable.
final blockStatusSourceProvider = Provider<BlockStatusSource>(
  (ref) => HttpBlockStatusSource(
    client: ref.watch(httpClientProvider),
    userAgent: userAgent,
  ),
);

final feedFetcherProvider = Provider<FeedFetcher>(
  (ref) =>
      FeedFetcher(client: ref.watch(httpClientProvider), userAgent: userAgent),
);

/// Finds the feed of a pasted web page URL (S2); direct from the host, like
/// feeds (D10).
final feedPageFinderProvider = Provider<FeedPageFinder>(
  (ref) => FeedPageFinder(
    client: ref.watch(httpClientProvider),
    userAgent: userAgent,
  ),
);

/// Asks iVoox how big the audio file it serves is, to tell a preview from the
/// whole episode before playing (I2).
final ivooxPreviewProbeProvider = Provider<IvooxPreviewProbe>(
  (ref) => IvooxPreviewProbe(
    client: ref.watch(httpClientProvider),
    userAgent: userAgent,
  ),
);

/// The size in bytes of the audio file served at an iVoox enclosure URL, or
/// null when it cannot be told (offline, error). An answer is kept for the
/// session (the rows of a list, the notice on play and the full player share
/// one probe per URL); a failure is not, so it is asked again later.
final ivooxServedBytesProvider = FutureProvider.autoDispose.family<int?, Uri>((
  ref,
  url,
) async {
  final served = await ref.watch(ivooxPreviewProbeProvider).servedBytes(url);
  if (served != null) ref.keepAlive();
  return served;
});

/// Podcast search: our server (when `BLACKHOLECAST_API_URL` is set) and iTunes
/// at the same time, joined (S1, S8).
final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  final client = ref.watch(httpClientProvider);
  final apiClient = ref.watch(apiHttpClientProvider);
  final server = Uri.tryParse(searchApiUrl.trim());
  return MergedSearchRepository(
    primary: server == null || server.host.isEmpty
        ? null
        : ServerSearchRepository(
            baseUrl: server,
            client: apiClient,
            userAgent: userAgent,
            appToken: searchAppToken,
          ),
    secondary: ItunesSearchRepository(client: client, userAgent: userAgent),
  );
});

/// Whether this build has a server to hold accounts: `BLACKHOLECAST_API_URL`
/// set to an `https` URL (search keeps working with `http`). Without one the Account section only says so.
final accountsAvailableProvider = Provider<bool>(
  (ref) => AccountApi.isUsableBase(
    Uri.tryParse(searchApiUrl.trim()),
    allowCleartext: _allowCleartextAccounts,
  ),
);

/// Only a debug build, and only when asked for with a dart-define.
const _allowCleartextAccounts = kDebugMode && accountsAllowCleartextRequested;

/// The account tokens in the platform keychain. Tests override it.
final accountTokenStoreProvider = Provider<AccountTokenStore>(
  (ref) => const SecureAccountTokenStore(),
);

/// The account routes of our server; null in a build without a server.
final accountApiProvider = Provider<AccountApi?>((ref) {
  if (!ref.watch(accountsAvailableProvider)) return null;
  return AccountApi(
    baseUrl: Uri.parse(searchApiUrl.trim()),
    client: ref.watch(apiHttpClientProvider),
    userAgent: userAgent,
    appToken: searchAppToken,
    allowCleartext: _allowCleartextAccounts,
  );
});

/// The tokens of this device: `accessToken()` is what callers that act for
/// the signed-in user (the sync client) use. Null in a build without a server.
final authSessionProvider = Provider<AuthSession?>((ref) {
  final api = ref.watch(accountApiProvider);
  if (api == null) return null;
  return AuthSession(api: api, store: ref.watch(accountTokenStoreProvider));
});

/// The optional account (S16–S20).
final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  final api = ref.watch(accountApiProvider);
  final session = ref.watch(authSessionProvider);
  if (api == null || session == null) {
    return const UnavailableAccountRepository();
  }
  return ServerAccountRepository(
    api: api,
    session: session,
    deviceName: defaultDeviceName(),
  );
});

/// Whether this device is signed in; signed out until the keychain is read.
final accountStateProvider = StreamProvider<AccountState>(
  (ref) => ref.watch(accountRepositoryProvider).watch(),
);

/// The wall clock of the account screens (the resend countdown runs to a
/// deadline on it). Tests override it.
final accountClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The sync engine of a signed-in account (S18); null in a build without a
/// server. New subscriptions from other devices are fetched with the podcast
/// repository, and a remote unsubscribe also deletes that podcast's downloads
/// and saved login, like a local one.
final syncEngineProvider = Provider<SyncRunner?>((ref) {
  final api = ref.watch(accountApiProvider);
  final session = ref.watch(authSessionProvider);
  if (api == null || session == null) return null;
  final podcasts = ref.watch(podcastRepositoryProvider);
  final transcripts = ref.watch(episodeTranscriptsProvider);
  return SyncEngine(
    db: ref.watch(databaseProvider),
    transport: api,
    transcripts: api,
    generatedFiles: transcripts is GeneratedTranscriptFiles
        ? transcripts as GeneratedTranscriptFiles
        : null,
    credentials: session.credentials,
    commit: session.commit,
    refreshFeed: (feedUrl) async {
      await podcasts.refresh(feedUrl);
    },
    onRemoteUnsubscribed: podcasts.cleanUpRemoteUnsubscribe,
  );
});

/// When sync runs and where it stands (see [SyncController]). Created with
/// the first reader, which starts it.
final syncControllerProvider = Provider<SyncController>((ref) {
  final controller = SyncController(
    blockStatus: ref.watch(blockStatusSourceProvider),
    runner: ref.watch(syncEngineProvider) ?? const DisabledSyncRunner(),
    account: ref.watch(accountRepositoryProvider).watch(),
    isForeground: () => ref.read(appForegroundProvider).value,
  );
  ref.onDispose(controller.dispose);
  controller.start();
  return controller;
});

/// The status of the sync, for the Account section.
final syncStatusProvider = StreamProvider<SyncStatus>((ref) {
  final controller = ref.watch(syncControllerProvider);
  // The current status first, then every change, with no gap in between.
  return Stream<SyncStatus>.multi((out) {
    out.add(controller.status);
    final sub = controller.statuses.listen(out.add);
    out.onCancel = sub.cancel;
  });
});

/// The device database, closed with the container.
final databaseProvider = Provider<AppDatabase>((ref) {
  final database = openDeviceDatabase();
  ref.onDispose(database.close);
  return database;
});

/// Posts the new-episode notification and asks for its permission (S9).
/// Tests override it with a fake so no platform channel is touched.
final newEpisodeNotifierProvider = Provider<NewEpisodeNotifier>(
  (ref) => LocalNotificationsNotifier(),
);

/// Usernames and passwords of private feeds, in the platform keychain.
/// Tests override it with an in-memory fake.
final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => const SecureCredentialStore(),
);

final podcastRepositoryProvider = Provider<PodcastRepository>(
  (ref) => DriftPodcastRepository(
    ref.watch(databaseProvider),
    ref.watch(feedFetcherProvider),
    downloads: ref.watch(downloadManagerProvider),
    credentialStore: ref.watch(credentialStoreProvider),
  ),
);

/// Bytes the cover cache takes on disk (Settings, S7).
final imageCacheSizeProvider = FutureProvider.autoDispose<int>(
  (ref) => ref.watch(coverCacheManagerProvider).sizeBytes(),
);

final coverPreloaderProvider = Provider<CoverPreloader>(
  (ref) => CoverPreloader(ref.watch(coverCacheManagerProvider)),
);

/// Where the time of the last refresh of every feed is kept between starts
/// (T3 of `odd/tasks/build-23.md`). Tests that use the real controller
/// override it, so none opens the database for it.
final refreshStampStoreProvider = Provider<RefreshStampStore>(
  (ref) => SettingsRefreshStampStore(ref.watch(databaseProvider)),
);

/// Starts feed refreshes (app start, resume, pull-to-refresh). After each
/// foreground refresh the auto-downloader looks for new episodes (S11) and the
/// subscribed podcasts' covers are preloaded into the cover cache (S6).
final feedRefreshControllerProvider = Provider<FeedRefreshController>(
  (ref) => FeedRefreshController(
    ref.watch(podcastRepositoryProvider),
    stampStore: ref.watch(refreshStampStoreProvider),
    onRefreshed: () async {
      // A foreground refresh is a sync trigger (S18); it never waits for it.
      ref.read(syncControllerProvider).requestSync();
      unawaited(_preloadCovers(ref));
      await ref.read(autoDownloaderProvider).run();
    },
  ),
);

/// Preloads the cover of every subscription (S6); never waits for the caller
/// and never throws.
Future<void> _preloadCovers(Ref ref) async {
  try {
    final podcasts = await ref
        .read(podcastRepositoryProvider)
        .watchSubscriptions()
        .first;
    await ref
        .read(coverPreloaderProvider)
        .preload(podcasts.map((p) => p.imageUrl));
  } catch (_) {
    // Covers are a nicety: a failure here is not the refresh's.
  }
}

/// The problem of the last refresh of one podcast, null when it succeeded.
final refreshProblemProvider = StreamProvider.family<RefreshProblem?, Uri>(
  (ref, feedUrl) =>
      ref.watch(podcastRepositoryProvider).watchRefreshProblem(feedUrl),
);

/// The subscribed feeds whose saved login cannot be read (normalized URLs):
/// one query the Library rows and tiles share.
final loginUnreadableFeedsProvider = StreamProvider<Set<Uri>>(
  (ref) => ref.watch(podcastRepositoryProvider).watchLoginUnreadableFeeds(),
);

final episodeStateRepositoryProvider = Provider<EpisodeStateRepository>(
  (ref) => DriftEpisodeStateRepository(ref.watch(databaseProvider)),
);

/// The transfer engine under the downloads (`background_downloader`). Tests
/// override it with a fake so no platform channel is touched; it is only used
/// once `DownloadManager.start` runs (`bootstrapAudio`).
final downloaderProvider = Provider<Downloader>(
  (ref) => BackgroundDownloader(),
);

/// Episode downloads (S11). One instance, shared with the player and the
/// state repository; `bootstrapAudio` overrides it with the started one.
/// Disposed with the container (which also disposes the downloader).
final downloadManagerProvider = Provider<DownloadManager>((ref) {
  final manager = DriftDownloadManager(
    ref.watch(databaseProvider),
    ref.watch(downloaderProvider),
    ref.watch(playbackSettingsRepositoryProvider),
    userAgent: userAgent,
  );
  ref.onDispose(manager.dispose);
  return manager;
});

/// Finds the chapters of an episode (S8): its `podcast:chapters` file, else
/// the ID3 chapters of the audio, with what was saved with a download first.
/// `bootstrapAudio` overrides it with the instance the player uses; tests
/// override it with a fake so nothing touches the network.
final episodeChaptersProvider = Provider<EpisodeChapters>((ref) {
  final downloads = ref.watch(downloadManagerProvider);
  return ChaptersService(
    http: CompanionHttp(
      client: ref.watch(httpClientProvider),
      userAgent: userAgent,
    ),
    store: downloads,
    localFiles: downloads,
    credentials: ref.watch(credentialStoreProvider),
  );
});

/// The device language as a BCP 47 tag (`es-ES`), for choosing among the
/// transcripts of a feed (S14). Tests override it.
final deviceLanguageProvider = Provider<String>(
  (ref) => PlatformDispatcher.instance.locale.toLanguageTag(),
);

/// The transcript language the user chose for each podcast: one row per
/// podcast in the local `settings` table (`transcript_language:<feed URL>`),
/// device only, never synced, no schema change.
final transcriptPreferencesProvider = Provider<TranscriptPreferences>(
  (ref) => _SettingsTranscriptPreferences(ref.watch(databaseProvider)),
);

class _SettingsTranscriptPreferences implements TranscriptPreferences {
  _SettingsTranscriptPreferences(this._db);

  final AppDatabase _db;

  String _key(Uri feedUrl) =>
      '${LocalSettings.transcriptLanguagePrefix}${normalizeFeedUrl(feedUrl)}';

  @override
  Future<String?> language(Uri feedUrl) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_key(feedUrl)))).getSingleOrNull();
    final value = row?.value.trim();
    return value == null || value.isEmpty ? null : value;
  }

  @override
  Future<void> setLanguage(Uri feedUrl, String? language) async {
    final value = language?.trim() ?? '';
    if (value.isEmpty) {
      await (_db.delete(
        _db.settings,
      )..where((s) => s.key.equals(_key(feedUrl)))).go();
      return;
    }
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: _key(feedUrl), value: value),
        );
  }
}

/// The search index of transcript lines (transcripts S4): what the
/// transcript service writes and the unified search reads.
final transcriptIndexProvider = Provider<TranscriptIndex>(
  (ref) => DriftTranscriptIndex(ref.watch(databaseProvider)),
);

/// The files of the transcripts generated on this device, outside the
/// downloads (kept when a download is deleted), excluded from backups like the
/// models.
final generatedTranscriptStoreProvider = Provider<GeneratedTranscriptStore>(
  (ref) => openGeneratedTranscriptStore(),
);

/// The store of the transcripts generated on this device (one folder; every
/// instance sees the same files).
GeneratedTranscriptStore openGeneratedTranscriptStore() =>
    GeneratedTranscriptStore(
      directory: () async {
        final support = await appDataDirectory();
        return Directory('${support.path}/generated_transcripts');
      },
      storage: PlatformDeviceStorage(),
    );

/// Builds the "Export all your data" ZIP (D22 phase 5). Tests override it
/// with a fake.
final dataExporterProvider = Provider<DataExporter>(
  (ref) => ArchiveDataExporter(
    db: ref.watch(databaseProvider),
    transcripts: ref.watch(generatedTranscriptStoreProvider),
    tempDirectory: getTemporaryDirectory,
    appVersion: appVersion,
  ),
);

/// Imports a "Export all your data" ZIP (D22 phase 5, T2): merges it with the
/// sync rules, whether or not an account is signed in; new subscriptions are
/// fetched and the downloads of removed ones deleted like for a remote change.
/// Tests override it with a fake.
final dataImporterProvider = Provider<DataImporter>((ref) {
  final podcasts = ref.watch(podcastRepositoryProvider);
  final transcripts = ref.watch(episodeTranscriptsProvider);
  return ArchiveDataImporter(
    engine: SyncEngine.merging(
      db: ref.watch(databaseProvider),
      refreshFeed: (feedUrl) async {
        await podcasts.refresh(feedUrl);
      },
      onRemoteUnsubscribed: podcasts.cleanUpRemoteUnsubscribe,
      generatedFiles: transcripts is GeneratedTranscriptFiles
          ? transcripts as GeneratedTranscriptFiles
          : null,
    ),
    tempDirectory: getTemporaryDirectory,
  );
});

/// File chooser for the data import. Tests override it with a fake.
final dataArchivePickerProvider = Provider<DataArchivePicker>(
  (ref) => const SystemDataArchivePicker(),
);

/// Finds the transcripts of an episode (S14): what was saved with the
/// download, else the file over HTTP. Tests override it with a fake.
final episodeTranscriptsProvider = Provider<EpisodeTranscripts>((ref) {
  return TranscriptsService(
    http: CompanionHttp(
      client: ref.watch(httpClientProvider),
      userAgent: userAgent,
    ),
    store: ref.watch(downloadManagerProvider),
    credentials: ref.watch(credentialStoreProvider),
    deviceLanguage: () => ref.read(deviceLanguageProvider),
    // Resolved on first use: building the service opens no database.
    index: _LazyTranscriptIndex(() => ref.read(transcriptIndexProvider)),
    // Generated transcripts live outside the downloads (kept when a download
    // is deleted), excluded from backups like the models.
    generated: ref.watch(generatedTranscriptStoreProvider),
    // What this device generates and deletes is recorded for sync (D35).
    ledger: _LazyLedger(() => ref.read(generatedTranscriptsProvider)),
    downloadedEpisodes: () async => [
      for (final d in await ref.read(downloadManagerProvider).watchAll().first)
        if (d.status == DownloadStatus.downloaded) (d.feedUrl, d.guid),
    ],
    isDownloaded: (feedUrl, guid) async {
      final download = await ref
          .read(downloadManagerProvider)
          .get(feedUrl, guid);
      return download?.status == DownloadStatus.downloaded;
    },
  );
});

/// The sync metadata of the generated transcripts (D35, schema v18): what
/// this device records when it saves or deletes one, the "transcript quota
/// full" state and where a transcript comes from.
final generatedTranscriptsProvider = Provider<DriftGeneratedTranscripts>(
  (ref) => DriftGeneratedTranscripts(
    ref.watch(databaseProvider),
    platform: syncPlatformName(defaultTargetPlatform),
  ),
);

/// Whether the server's transcript quota is full (T6 tells the user): this
/// device uploads no transcript until one is deleted.
final transcriptQuotaFullProvider = StreamProvider<bool>(
  (ref) => ref.watch(generatedTranscriptsProvider).watchQuotaFull(),
);

/// Where the generated transcript of an episode (feed URL, GUID) comes from:
/// null when there is none. `fromOtherDevice` is true for one a different
/// device generated (that device's id is opaque: nothing says it is a Mac) and
/// `downloaded` is false while it waits to be fetched.
final generatedTranscriptSyncInfoProvider = FutureProvider.autoDispose
    .family<GeneratedTranscriptSyncInfo?, (Uri, String)>(
      (ref, episode) =>
          ref.watch(generatedTranscriptsProvider).info(episode.$1, episode.$2),
    );

/// How many generated transcripts are kept and the space they use (Settings >
/// Storage). Invalidate after a deletion.
final generatedTranscriptsUsageProvider =
    FutureProvider.autoDispose<GeneratedTranscriptsUsage>(
      (ref) => ref.read(episodeTranscriptsProvider).generatedUsage(),
    );

/// Saves the chapters file next to every finished download (S8), and the
/// transcript (S14). Read by
/// `DownloadAutomation`, so it runs for as long as the app is open.
final chapterDownloadsProvider = Provider<ChapterDownloads>((ref) {
  final watcher = ChapterDownloads(
    downloads: ref.watch(downloadManagerProvider),
    podcasts: ref.watch(podcastRepositoryProvider),
    chapters: ref.watch(episodeChaptersProvider),
    transcripts: ref.watch(episodeTranscriptsProvider),
  )..start();
  ref.onDispose(watcher.dispose);
  return watcher;
});

/// Per-podcast download settings (S10): auto-download and the keep limit.
final podcastDownloadSettingsRepositoryProvider =
    Provider<PodcastDownloadSettingsRepository>(
      (ref) =>
          DriftPodcastDownloadSettingsRepository(ref.watch(databaseProvider)),
    );

/// The download settings of one podcast; the defaults until loaded.
final podcastDownloadSettingsProvider =
    StreamProvider.family<PodcastDownloadSettings, Uri>(
      (ref, feedUrl) =>
          ref.watch(podcastDownloadSettingsRepositoryProvider).watch(feedUrl),
    );

/// Downloads the new episodes of the podcasts with auto-download on while the
/// app is open, and applies the keep limit (S11). Started by
/// `DownloadAutomation`. Tests override it with a fake.
final autoDownloaderProvider = Provider<AutoDownloader>((ref) {
  final downloader = DriftAutoDownloader(
    ref.watch(databaseProvider),
    ref.watch(downloadManagerProvider),
    isForeground: () => ref.read(appForegroundProvider).value,
  );
  ref.onDispose(downloader.dispose);
  return downloader;
});

/// Whether the app is in the foreground, kept by `DownloadAutomation` from
/// the lifecycle; automatic downloads only start then. Optimistic until the
/// first lifecycle change (tests, the first frame).
class AppForeground {
  bool value = true;
}

final appForegroundProvider = Provider<AppForeground>((ref) => AppForeground());

/// Deletes the download of an episode once it is played (S12). Started by
/// `DownloadAutomation`.
final deleteAfterListeningProvider = Provider<DeleteAfterListening>((ref) {
  final service = DeleteAfterListening(
    states: ref.watch(episodeStateRepositoryProvider),
    downloads: ref.watch(downloadManagerProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// The device's connection type (`connectivity_plus`), read only once a
/// widget watches [networkTypeProvider]. Tests override it with a fake so no
/// platform channel is touched.
final networkStatusProvider = Provider<NetworkStatus>(
  (ref) => ConnectivityNetworkStatus(),
);

/// The current connection type; no value until the first reading, which the
/// UI treats as "no claim" (the normal download states show).
final networkTypeProvider = StreamProvider<NetworkType>(
  (ref) => ref.watch(networkStatusProvider).watch(),
);

/// Downloads, verifies and deletes the on-device transcription models (D34,
/// S2). Models live in `<application support>/transcription_models/`, outside
/// backups; they go over Wi-Fi unless "Download using mobile data" is on.
/// Tests override it with `FakeModelManager`.
final transcriptionModelManagerProvider = Provider<ModelManager>((ref) {
  final manager = HttpModelManager(
    directory: () async {
      final support = await appDataDirectory();
      return Directory('${support.path}/transcription_models');
    },
    client: ref.watch(httpClientProvider),
    network: ref.watch(networkStatusProvider),
    allowMobileData: () async =>
        (await ref.read(playbackSettingsRepositoryProvider).watch().first)
            .allowMobileData,
    storage: PlatformDeviceStorage(),
    userAgent: userAgent,
  );
  ref.onDispose(manager.dispose);
  unawaited(manager.start());
  // The speed check watches this manager for a download that finishes; it
  // lives as long as the manager does (read after this provider is built: it
  // depends on it). The read goes through the container: the manager only
  // starts the check, it does not depend on it, and a `ref.read` here would
  // make the two providers a circular dependency.
  Future.microtask(() {
    if (ref.mounted) ref.container.read(transcriptionBenchmarkProvider);
  });
  return manager;
});

/// The state of every model; the Settings > Storage rows watch it.
final transcriptionModelStatusesProvider =
    StreamProvider<Map<TranscriptionModelId, ModelStatus>>(
      (ref) => ref.watch(transcriptionModelManagerProvider).watch(),
    );

/// The model "Transcribe" uses by default (device only, standard until
/// chosen). Tests override it.
final transcriptionModelPreferencesProvider =
    Provider<TranscriptionModelPreferences>(
      (ref) =>
          SettingsTranscriptionModelPreferences(ref.watch(databaseProvider)),
    );

final defaultTranscriptionModelProvider = StreamProvider<TranscriptionModelId>(
  (ref) => ref.watch(transcriptionModelPreferencesProvider).watchDefault(),
);

/// The on-device speech-to-text engine (whisper.cpp, D34). Tests override it
/// with `FakeTranscriptionEngine`.
final transcriptionEngineProvider = Provider<TranscriptionEngine>(
  (ref) => WhisperTranscriptionEngine(),
);

/// The device's thermal state (S9). Tests override it.
final thermalMonitorProvider = Provider<ThermalMonitor>(
  (ref) => PlatformThermalMonitor(),
);

/// Whether the app is in the foreground (S3). Only iOS refuses GPU work from
/// the background, so only there a transcription job pauses with the app.
/// Tests override it.
final transcriptionForegroundProvider = Provider<TranscriptionForeground>((
  ref,
) {
  if (defaultTargetPlatform != TargetPlatform.iOS) {
    return const AlwaysForeground();
  }
  final foreground = LifecycleForeground();
  ref.onDispose(foreground.dispose);
  return foreground;
});

/// The job that transcribes a downloaded episode on the device, one at a time
/// (D34, T4): chunks, progress, thermal pause, cancel, and the result saved
/// beside the download and indexed. The UI (T5) watches it per episode.
final transcriptionJobsProvider = Provider<TranscriptionJobs>((ref) {
  final jobs = EngineTranscriptionJobs(
    engine: ref.watch(transcriptionEngineProvider),
    models: ref.watch(transcriptionModelManagerProvider),
    files: ref.watch(localEpisodeFilesProvider),
    transcripts: ref.watch(episodeTranscriptsProvider),
    thermal: ref.watch(thermalMonitorProvider),
    foreground: ref.watch(transcriptionForegroundProvider),
    speed: ref.watch(transcriptionSpeedStoreProvider),
    preemptBenchmark: () => ref.read(transcriptionBenchmarkProvider).preempt(),
  );
  ref.onDispose(jobs.dispose);
  return jobs;
});

/// The measured speed of each model on this device (device only,
/// android-transcription T3). Tests override it.
final transcriptionSpeedStoreProvider = Provider<TranscriptionSpeedStore>(
  (ref) => SettingsTranscriptionSpeedStore(ref.watch(databaseProvider)),
);

/// The measured real-time factor per model, as the Settings row and the
/// "this would take long" notice read it.
final transcriptionSpeedsProvider =
    StreamProvider<Map<TranscriptionModelId, double>>(
      (ref) => ref.watch(transcriptionSpeedStoreProvider).watch(),
    );

/// The speed check that runs after a model download (T3 a). Created with the
/// model manager (nothing can finish downloading before that) and kept for
/// the life of the app.
final Provider<TranscriptionBenchmark> transcriptionBenchmarkProvider =
    Provider<TranscriptionBenchmark>((ref) {
      final benchmark = TranscriptionBenchmark(
        engine: ref.watch(transcriptionEngineProvider),
        models: ref.watch(transcriptionModelManagerProvider),
        files: ref.watch(downloadManagerProvider),
        downloads: () => ref.read(downloadManagerProvider).watchAll().first,
        speed: ref.watch(transcriptionSpeedStoreProvider),
        thermal: ref.watch(thermalMonitorProvider),
        jobActive: () => ref.read(transcriptionJobsProvider).active != null,
        language: () =>
            whisperLanguageCode(ref.read(deviceLanguageProvider)) ?? 'en',
      )..start();
      ref.onDispose(() => unawaited(benchmark.dispose()));
      return benchmark;
    });

/// The state of the transcription job of one episode (feed URL and GUID):
/// idle without a job. The player card, the buttons and the sheet watch it.
final transcriptionJobStateProvider = StreamProvider.autoDispose
    .family<TranscriptionJobState, ({Uri feedUrl, String guid})>((ref, key) {
      final jobs = ref.watch(transcriptionJobsProvider);
      return jobs.watch(key.feedUrl, key.guid);
    });

/// Free space where the models are stored, in bytes; null when the platform
/// cannot tell (the sheet then shows no figure). Tests override it.
final transcriptionFreeSpaceProvider = FutureProvider.autoDispose<int?>((
  ref,
) async {
  try {
    final support = await appDataDirectory();
    return await PlatformDeviceStorage().freeSpace(support.path);
  } catch (_) {
    return null;
  }
});

/// Every download, newest request first.
final downloadsProvider = StreamProvider<List<EpisodeDownload>>(
  (ref) => ref.watch(downloadManagerProvider).watchAll(),
);

/// The downloads of one podcast by episode GUID; a missing GUID is "not
/// downloaded".
final podcastDownloadsProvider =
    StreamProvider.family<Map<String, EpisodeDownload>, Uri>(
      (ref, feedUrl) =>
          ref.watch(downloadManagerProvider).watchPodcast(feedUrl),
    );

/// The user's own audio files (My files, I42). One instance; `bootstrapAudio`
/// overrides it with the one the player resolves local files with.
final localFileLibraryProvider = Provider<LocalFileLibrary>(
  (ref) => DriftLocalFileLibrary(
    ref.watch(databaseProvider),
    transcripts: ref.watch(generatedTranscriptStoreProvider),
  ),
);

/// Where the audio of an episode or a file of My files is on the device: the
/// player's and the transcription's one lookup (a file of My files first, then
/// the downloads).
final localEpisodeFilesProvider = Provider<LocalEpisodeFiles>(
  (ref) => LocalFilesEpisodeFiles(
    ref.watch(localFileLibraryProvider),
    ref.watch(downloadManagerProvider),
  ),
);

/// The files of My files, newest first. The first read of a session also asks
/// the library to complete the untagged iVoox files from the followed podcasts
/// (S15; local data only, a no-op when nothing matches, and the list updates
/// itself when it changes a row).
final localFilesProvider = StreamProvider<List<LocalFile>>((ref) {
  final library = ref.watch(localFileLibraryProvider);
  unawaited(
    library.completeFromFollowed().then<void>((_) {}).catchError((Object e) {
      debugPrint('My files completion failed (${e.runtimeType}).');
    }),
  );
  return library.watchAll();
});

/// Bytes the copies of My files use.
final localFilesBytesProvider = StreamProvider<int>(
  (ref) => ref.watch(localFileLibraryProvider).watchTotalBytes(),
);

/// Bytes used by downloaded episodes.
final downloadedBytesProvider = StreamProvider<int>(
  (ref) => ref.watch(downloadManagerProvider).watchTotalBytes(),
);

/// The Up Next queue (S9).
final queueRepositoryProvider = Provider<QueueRepository>(
  (ref) => DriftQueueRepository(ref.watch(databaseProvider)),
);

/// The queued episodes in play order, with their podcast and episode data.
final queueProvider = StreamProvider<List<QueueEntry>>(
  (ref) => ref.watch(queueRepositoryProvider).watch(),
);

/// File chooser for OPML import (S4). Tests override it with a fake.
final opmlFilePickerProvider = Provider<OpmlFilePicker>(
  (ref) => const SystemOpmlFilePicker(),
);

/// Files opened with the app from outside (Files, Finder, file managers);
/// overridden in `main` where the platform has a native side.
final incomingOpmlSourceProvider = Provider<IncomingOpmlSource>(
  (ref) => const NoIncomingOpmlSource(),
);

/// Reads a file the OS gave the app by path (a dropped `.opml` or `.zip` on
/// Windows and Linux); tests override it with a fake.
final openedFileReaderProvider = Provider<OpenedFileReader>(
  (ref) => readOpenedFile,
);

/// Whether a dropped path is a regular file (not a folder, a device or a
/// missing path); tests override it with a fake.
final regularFileCheckProvider = Provider<Future<bool> Function(String path)>(
  (ref) =>
      (path) async =>
          await FileSystemEntity.type(path) == FileSystemEntityType.file,
);

/// Files dragged onto the window (macOS, Windows, Linux); overridden in `main` where the
/// platform has a native side.
final fileDropSourceProvider = Provider<FileDropSource>(
  (ref) => const NoFileDropSource(),
);

/// Where exports go: the share sheet on iOS and Android, the system save
/// dialog on desktop. Tests override it with a fake.
final fileSharerProvider = Provider<FileSharer>(
  (ref) => fileSharerFor(defaultTargetPlatform),
);

/// The disk cache of cover thumbnails (S2). Tests override it with a fake that
/// never touches the network or the disk.
final coverCacheManagerProvider = Provider<CoverCacheManager>(
  (ref) => CoverCacheManager(),
);

final subscriptionsProvider = StreamProvider<List<Podcast>>((ref) {
  // Day-dependent screens (date lines, new-episode dots, relative labels,
  // "published within N days") rebuild on the subscriptions. A refresh that
  // changes nothing no longer emits, so the day change re-reads the list once.
  ref.watch(localDayProvider);
  return ref.watch(podcastRepositoryProvider).watchSubscriptions();
});

/// What Home reads of the subscriptions (T2b of `odd/tasks/build-23.md`): the
/// podcasts with only the episodes Home can show, see
/// [PodcastRepository.watchHomePodcasts]. It is cheap where the full list is
/// the read of every episode, so Home does not wait for that. Only Home's
/// new episodes, continue listening and subscription count may use it: a
/// podcast from here is not the whole podcast.
final homePodcastsProvider = StreamProvider<List<Podcast>>((ref) {
  ref.watch(localDayProvider);
  // Marked here, whatever the repository: nothing from this stream may stand
  // in for the stored podcast (see [Podcast.partial]).
  return ref
      .watch(podcastRepositoryProvider)
      .watchHomePodcasts()
      .map((list) => [for (final p in list) p.asPartial()]);
});

/// Foreground audio player, disposed with the container.
///
/// Production overrides this with the player `bootstrapAudio` builds (just_audio
/// interruptions off: `AudioSessionController` owns them). This default, with
/// just_audio's own handling, only serves tests and callers without bootstrap.
final Provider<EpisodePlayer> episodePlayerProvider = Provider<EpisodePlayer>((
  ref,
) {
  final player = JustAudioEpisodePlayer(
    states: ref.watch(episodeStateRepositoryProvider),
    localFiles: LocalFilesEpisodeFiles(
      ref.watch(localFileLibraryProvider),
      ref.watch(downloadManagerProvider),
    ),
    podcastSettings: ref.watch(podcastPlaybackSettingsRepositoryProvider),
    chapters: ref.watch(episodeChaptersProvider),
    recentErrors: ref.watch(recentErrorStoreProvider),
  );
  ref.onDispose(player.dispose);
  return player;
});

/// Saves the listening position of whatever [episodePlayerProvider] plays,
/// for as long as the container lives. Watched by the providers that start or
/// show playback, so it exists whenever playback does.
final listeningProgressProvider = Provider<ListeningProgressTracker>((ref) {
  final tracker = ListeningProgressTracker(
    ref.watch(episodePlayerProvider),
    ref.watch(episodeStateRepositoryProvider),
    clips: ref.watch(clipControllerProvider),
  );
  ref.onDispose(tracker.dispose);
  return tracker;
});

/// The listening history (S2, S3, synced).
final historyRepositoryProvider = Provider<HistoryRepository>(
  (ref) => DriftHistoryRepository(ref.watch(databaseProvider)),
);

/// The history entries, last listen first; removed ones are not listed.
final historyProvider = StreamProvider<List<HistoryEntry>>(
  (ref) => ref.watch(historyRepositoryProvider).watch(),
);

/// Records what [episodePlayerProvider] plays in the history after 30 s of
/// playback, for as long as the container lives. Watched by the providers that
/// start or show playback, like [listeningProgressProvider].
final listeningHistoryRecorderProvider = Provider<ListeningHistoryRecorder>((
  ref,
) {
  // The repository is resolved on the first write, not here: watching this
  // provider (with playback) must not open the database.
  final recorder = ListeningHistoryRecorder(
    ref.watch(episodePlayerProvider),
    _LazyHistoryRepository(() => ref.read(historyRepositoryProvider)),
    clips: ref.watch(clipControllerProvider),
  );
  ref.onDispose(recorder.dispose);
  return recorder;
});

/// The listening statistics (S3, synced): the counters of this device and
/// the totals over every device of the account.
final listeningStatsRepositoryProvider = Provider<ListeningStatsRepository>(
  (ref) => DriftListeningStatsRepository(ref.watch(databaseProvider)),
);

/// What the Statistics screen asks for: the local dates `from` (inclusive) and
/// `to` (exclusive), either null for no bound, and how the chart groups days.
typedef StatsQuery = (DateTime?, DateTime?, StatsBucket);

/// The statistics of one [StatsQuery] (S3), live.
final listeningStatsProvider = StreamProvider.autoDispose
    .family<ListeningStats, StatsQuery>(
      (ref, query) => ref
          .watch(listeningStatsRepositoryProvider)
          .watch(
            StatsRange(from: query.$1, to: query.$2),
            bucket: query.$3,
          ),
    );

/// Counts what [episodePlayerProvider] plays for the statistics and writes it
/// in batches (see `ListeningStatsAccumulator`), for as long as the container
/// lives. Watched by the providers that start or show playback; the app
/// lifecycle flush writes what it holds when the app leaves the foreground.
final listeningStatsAccumulatorProvider = Provider<ListeningStatsAccumulator>((
  ref,
) {
  // The repository is resolved on the first write, not here: watching this
  // provider (with playback) must not open the database.
  final accumulator = ListeningStatsAccumulator(
    ref.watch(episodePlayerProvider),
    _LazyListeningStatsRepository(
      () => ref.read(listeningStatsRepositoryProvider),
    ),
    clips: ref.watch(clipControllerProvider),
  );
  ref.onDispose(accumulator.dispose);
  return accumulator;
});

/// The appearance mode (device only, never synced).
///
/// The app root watches it, so by default it never opens the database: it is
/// always System until bootstrap overrides it with the stored setting
/// ([SettingsAppearanceRepository]). A failed start-up and tests that build
/// the app without a database get System.
final appearanceRepositoryProvider = Provider<AppearanceRepository>(
  (ref) => const _SystemAppearance(),
);

/// The appearance mode (system until the first value arrives).
final appearanceProvider = StreamProvider<AppearanceMode>(
  (ref) => ref.watch(appearanceRepositoryProvider).watch(),
);

/// The chosen theme id (device only, never synced; S6).
///
/// Like [appearanceRepositoryProvider]: always the standard theme until
/// bootstrap overrides it with the stored setting.
final themeChoiceRepositoryProvider = Provider<ThemeChoiceRepository>(
  (ref) => const _StandardThemeChoice(),
);

/// The chosen theme id (the standard until the first value arrives).
final themeChoiceProvider = StreamProvider<String>(
  (ref) => ref.watch(themeChoiceRepositoryProvider).watch(),
);

/// The bundled themes, loaded with the strict loader (see
/// [loadBundledThemes]); empty until loaded.
final bundledThemesProvider = FutureProvider<List<BhcThemeFile>>(
  (ref) => loadBundledThemes(),
);

/// The theme to apply: the bundled one with the chosen id, else the standard
/// theme (unknown id, or themes not loaded yet).
final selectedThemeProvider = Provider<BhcThemeFile>((ref) {
  final id = ref.watch(themeChoiceProvider).value ?? defaultThemeId;
  final themes = ref.watch(bundledThemesProvider).value ?? const [];
  for (final theme in themes) {
    if (theme.id == id) return theme;
  }
  return BhcThemeFile.standard;
});

/// The Library's remembered view and sort (device only, never synced).
///
/// In memory by default (tests, no database); bootstrap overrides it with
/// [SettingsLibraryPreferences].
final libraryPreferencesRepositoryProvider =
    Provider<LibraryPreferencesRepository>(
      (ref) => InMemoryLibraryPreferences(),
    );

/// The Library's choices (the defaults until the first value arrives).
final libraryPreferencesProvider = StreamProvider<LibraryPreferences>(
  (ref) => ref.watch(libraryPreferencesRepositoryProvider).watch(),
);

/// Time listened to each podcast, all time, by normalized feed URL (see
/// [PodcastSort.mostListened]). Read only while that sort is shown.
final listenedByPodcastProvider = Provider<Map<Uri, Duration>>((ref) {
  final stats = ref
      .watch(listeningStatsProvider((null, null, StatsBucket.year)))
      .value;
  if (stats == null) return const {};
  return {
    for (final p in stats.podcasts) normalizeFeedUrl(p.feedUrl): p.listened,
  };
});

/// [LibraryPreferencesRepository] held in memory.
class InMemoryLibraryPreferences implements LibraryPreferencesRepository {
  InMemoryLibraryPreferences([this._current = const LibraryPreferences()]);

  LibraryPreferences _current;
  final _changes = StreamController<LibraryPreferences>.broadcast();

  @override
  Stream<LibraryPreferences> watch() async* {
    yield _current;
    yield* _changes.stream;
  }

  void _set(LibraryPreferences next) {
    _current = next;
    _changes.add(next);
  }

  @override
  Future<void> setView(LibraryView view) async =>
      _set(_current.copyWith(view: view));

  @override
  Future<void> setSort(PodcastSort sort) async =>
      _set(_current.copyWith(sort: sort));
}

/// The Library's choices in the device's settings table
/// ([LocalSettings.libraryView], [LocalSettings.librarySort]); neither key is
/// in `SyncedSettings.keys`, so they never leave the device.
///
/// Like the appearance, read once before the first frame and then kept in
/// memory (only this repository writes the keys), so the Library starts on the
/// stored view without a flash and without a live database query.
class SettingsLibraryPreferences extends InMemoryLibraryPreferences {
  SettingsLibraryPreferences(this._db, super.initial);

  /// Reads the stored choices once (bootstrap, before the first frame).
  static Future<SettingsLibraryPreferences> load(AppDatabase db) async {
    final rows =
        await (db.select(db.settings)..where(
              (s) => s.key.isIn([
                LocalSettings.libraryView,
                LocalSettings.librarySort,
              ]),
            ))
            .get();
    final values = {for (final r in rows) r.key: r.value};
    return SettingsLibraryPreferences(
      db,
      LibraryPreferences(
        view: LibraryView.parse(values[LocalSettings.libraryView]),
        sort: PodcastSort.parse(values[LocalSettings.librarySort]),
      ),
    );
  }

  final AppDatabase _db;

  Future<void> _put(String key, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  @override
  Future<void> setView(LibraryView view) async {
    await super.setView(view);
    await _put(LocalSettings.libraryView, view.name);
  }

  @override
  Future<void> setSort(PodcastSort sort) async {
    await super.setSort(sort);
    await _put(LocalSettings.librarySort, sort.name);
  }
}

/// The podcast screen's and History's remembered choices (device only, never
/// synced; one global choice per screen).
///
/// In memory by default (tests, no database); bootstrap overrides it with
/// [SettingsScreenPreferences].
final screenPreferencesRepositoryProvider =
    Provider<ScreenPreferencesRepository>((ref) => InMemoryScreenPreferences());

/// The remembered choices (the defaults until the first value arrives).
final screenPreferencesProvider = StreamProvider<ScreenPreferences>(
  (ref) => ref.watch(screenPreferencesRepositoryProvider).watch(),
);

/// [ScreenPreferencesRepository] held in memory.
class InMemoryScreenPreferences implements ScreenPreferencesRepository {
  InMemoryScreenPreferences([this._current = const ScreenPreferences()]);

  ScreenPreferences _current;
  final _changes = StreamController<ScreenPreferences>.broadcast();

  @override
  ScreenPreferences get current => _current;

  @override
  Stream<ScreenPreferences> watch() async* {
    yield _current;
    yield* _changes.stream;
  }

  void _set(ScreenPreferences next) {
    _current = next;
    _changes.add(next);
  }

  @override
  Future<void> setPodcastFilter(EpisodeFilter filter) async =>
      _set(_current.copyWith(podcastFilter: filter));

  @override
  Future<void> setPodcastShowArchived(bool on) async =>
      _set(_current.copyWith(podcastShowArchived: on));

  @override
  Future<void> setHistoryFeed(String? feed) async => _set(
    feed == null
        ? _current.copyWith(clearHistoryFeed: true)
        : _current.copyWith(historyFeed: feed),
  );

  @override
  Future<void> setSidebarCollapsed(bool collapsed) async =>
      _set(_current.copyWith(sidebarCollapsed: collapsed));
}

/// The choices in the device's settings table ([LocalSettings.podcastFilter],
/// [LocalSettings.podcastShowArchived],
/// [LocalSettings.historyFeed]); none is in `SyncedSettings.keys`, so they
/// never leave the device. Read once before the first frame, like
/// [SettingsLibraryPreferences].
class SettingsScreenPreferences extends InMemoryScreenPreferences {
  SettingsScreenPreferences(this._db, super.initial);

  /// Reads the stored choices once (bootstrap, before the first frame).
  static Future<SettingsScreenPreferences> load(AppDatabase db) async {
    final rows =
        await (db.select(db.settings)..where(
              (s) => s.key.isIn([
                LocalSettings.podcastFilter,
                LocalSettings.podcastShowArchived,
                LocalSettings.historyFeed,
                LocalSettings.sidebarCollapsed,
              ]),
            ))
            .get();
    final values = {for (final r in rows) r.key: r.value};
    final feed = values[LocalSettings.historyFeed];
    return SettingsScreenPreferences(
      db,
      ScreenPreferences(
        podcastFilter: ScreenPreferences.parseFilter(
          values[LocalSettings.podcastFilter],
        ),
        podcastShowArchived:
            values[LocalSettings.podcastShowArchived] == 'true',
        historyFeed: feed == null || feed.isEmpty ? null : feed,
        sidebarCollapsed: values[LocalSettings.sidebarCollapsed] == 'true',
      ),
    );
  }

  final AppDatabase _db;

  Future<void> _put(String key, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  @override
  Future<void> setPodcastFilter(EpisodeFilter filter) async {
    await super.setPodcastFilter(filter);
    await _put(LocalSettings.podcastFilter, filter.name);
  }

  @override
  Future<void> setPodcastShowArchived(bool on) async {
    await super.setPodcastShowArchived(on);
    await _put(LocalSettings.podcastShowArchived, '$on');
  }

  @override
  Future<void> setHistoryFeed(String? feed) async {
    await super.setHistoryFeed(feed);
    await _put(LocalSettings.historyFeed, feed ?? '');
  }

  @override
  Future<void> setSidebarCollapsed(bool collapsed) async {
    await super.setSidebarCollapsed(collapsed);
    await _put(LocalSettings.sidebarCollapsed, '$collapsed');
  }
}

/// The silence trimming level and voice boost the user chose (device only for
/// now). Production overrides this with the stored choice (`bootstrapAudio`);
/// without it (tests) the effects are held in memory and start off.
final playbackEffectsStoreProvider = Provider<PlaybackEffectsStore>(
  (ref) => InMemoryPlaybackEffects(),
);

/// The effects in force: the current value, then every change.
final playbackEffectsProvider = StreamProvider<PlaybackEffects>((ref) async* {
  final store = ref.watch(playbackEffectsStoreProvider);
  yield store.current;
  yield* store.changes;
});

/// The effects chosen for the playing episode: its podcast's own trim level
/// and voice boost, else the general ones (see `PodcastEffects`, which does
/// the same for the audio engines). Without a playing episode, the general
/// effects.
final episodeEffectsProvider = Provider<PlaybackEffects>((ref) {
  final store = ref.watch(playbackEffectsStoreProvider);
  final global = ref.watch(playbackEffectsProvider).value ?? store.current;
  final feed = ref.watch(
    playbackStateProvider.select((s) => s.value?.podcast?.feedUrl),
  );
  if (feed == null) return global;
  final own = ref.watch(podcastPlaybackSettingsProvider(feed)).value;
  return (own ?? const PodcastPlaybackSettings()).effectiveEffects(global);
});

/// Opens web addresses outside the app (the creator support link, D23): the
/// system browser through `url_launcher`.
final externalLinkOpenerProvider = Provider<ExternalLinkOpener>(
  (ref) => const UrlLauncherOpener(),
);

/// The local record of recent errors (S15, S16). One instance writes the
/// file: production overrides this with the one `main` also gives the global
/// error hooks and the player; this default serves tests and callers without
/// bootstrap.
final recentErrorStoreProvider = Provider<RecentErrorStore>(
  (ref) => FileRecentErrorStore(),
);

/// Opens the "Report a problem" email draft in the user's mail app. Tests
/// override it.
final mailLinkOpenerProvider = Provider<MailLinkOpener>(
  (ref) => const UrlLauncherMailOpener(),
);

/// The OS name and version for the problem report ("macOS 15.2"). Tests
/// override it.
final platformDescriptionProvider = Provider<String>((ref) {
  final os = switch (Platform.operatingSystem) {
    'ios' => 'iOS',
    'macos' => 'macOS',
    'android' => 'Android',
    'windows' => 'Windows',
    'linux' => 'Linux',
    final other => other,
  };
  final version = Platform.operatingSystemVersion
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final text = '$os $version'.trim();
  return text.length > 80 ? text.substring(0, 80) : text;
});

/// Unified search (T1 of `odd/tasks/unified-search.md`): the local groups from
/// the device database, Discover from [searchRepositoryProvider].
final searchServiceProvider = Provider<SearchService>(
  (ref) => DriftSearchService(
    ref.watch(databaseProvider),
    ref.watch(searchRepositoryProvider),
  ),
);

/// The recent searches of the Search tab (device only, never synced).
final recentSearchesRepositoryProvider = Provider<RecentSearchesRepository>(
  (ref) => _SettingsRecentSearches(ref.watch(databaseProvider)),
);

/// The recent searches, most recent first.
final recentSearchesProvider = StreamProvider<List<String>>(
  (ref) => ref.watch(recentSearchesRepositoryProvider).watch(),
);

final playbackSettingsRepositoryProvider = Provider<PlaybackSettingsRepository>(
  (ref) => DriftPlaybackSettingsRepository(ref.watch(databaseProvider)),
);

/// The playback preferences: defaults until stored values load.
final playbackSettingsProvider = StreamProvider<PlaybackSettings>(
  (ref) => ref.watch(playbackSettingsRepositoryProvider).watch(),
);

/// Applies the stored default speed to the player now and after every change;
/// the player keeps it for every episode it plays. Watched by the providers
/// that start or show playback.
final playbackSettingsSyncProvider = Provider<void>((ref) {
  final player = ref.watch(episodePlayerProvider);
  final sub = ref
      .watch(playbackSettingsRepositoryProvider)
      .watch()
      .map((settings) => settings.speed)
      .distinct()
      .listen((speed) => unawaited(player.setSpeed(speed)));
  ref.onDispose(sub.cancel);
});

/// Per-podcast playback settings (S10, synced): speed, skip intro and skip
/// outro. The player reads them for the podcast it plays.
final podcastPlaybackSettingsRepositoryProvider =
    Provider<PodcastPlaybackSettingsRepository>(
      (ref) =>
          DriftPodcastPlaybackSettingsRepository(ref.watch(databaseProvider)),
    );

/// The playback settings of one podcast; the defaults until loaded.
final podcastPlaybackSettingsProvider =
    StreamProvider.family<PodcastPlaybackSettings, Uri>(
      (ref, feedUrl) =>
          ref.watch(podcastPlaybackSettingsRepositoryProvider).watch(feedUrl),
    );

/// The sleep timer, disposed with the container. Its fire flushes the
/// listening position through the progress tracker.
final sleepTimerProvider = Provider<SleepTimer>((ref) {
  final tracker = ref.watch(listeningProgressProvider);
  final timer = SleepTimer(
    ref.watch(episodePlayerProvider),
    flush: tracker.flush,
    settings: ref.watch(playbackSettingsRepositoryProvider),
  );
  ref.onDispose(timer.dispose);
  return timer;
});

/// The current sleep timer state, [SleepTimerOff] at first.
final sleepTimerStateProvider = StreamProvider<SleepTimerState>((ref) async* {
  final timer = ref.watch(sleepTimerProvider);
  yield timer.state;
  yield* timer.states;
});

/// Plays queued episodes (auto-advance on completion, "next episode", tapping
/// a queued episode). The single instance that reacts to a completion;
/// `bootstrapAudio` overrides it with the one the system handler uses.
/// Watched by the providers that start or show playback.
final queueAdvancerProvider = Provider<QueueAdvancer>((ref) {
  final advancer = QueueAdvancer(
    player: ref.watch(episodePlayerProvider),
    queue: ref.watch(queueRepositoryProvider),
    settings: ref.watch(playbackSettingsRepositoryProvider),
    sleepTimer: ref.watch(sleepTimerProvider),
    // Resolved when an empty queue continues with the podcast (D9).
    podcasts: () => ref.read(podcastRepositoryProvider),
    states: () => ref.read(episodeStateRepositoryProvider),
    // Read only, for a Previous right after a cold start.
    history: () => ref.read(historyRepositoryProvider),
    // A restart by Previous keeps the saved position for a while.
    holdPosition: (feedUrl, guid, position) => ref
        .read(listeningProgressProvider)
        .holdPosition(feedUrl, guid, position),
  );
  ref.onDispose(advancer.dispose);
  return advancer;
});

/// The system media handler (lock screen, notification, headset), created by
/// `bootstrapAudio` in `main` over the same player. Not defined elsewhere, so
/// tests and widgets never touch the platform; nothing in the UI reads it.
final audioHandlerProvider = Provider<EpisodeAudioHandler>(
  (ref) => throw UnimplementedError('Overridden in main by bootstrapAudio'),
);

/// Listening state of the episodes of one podcast, by GUID.
final episodeStatesProvider =
    StreamProvider.family<Map<String, EpisodeState>, Uri>(
      (ref, feedUrl) =>
          ref.watch(episodeStateRepositoryProvider).watchPodcast(feedUrl),
    );

/// Started episodes of every feed, most recently played first (S24).
final startedEpisodesProvider = StreamProvider<List<StartedEpisode>>(
  (ref) => ref.watch(episodeStateRepositoryProvider).watchStarted(),
);

/// The "Continue listening" row of Home: empty until both the started
/// episodes and the subscriptions ([homePodcastsProvider]) have loaded.
final continueListeningProvider = Provider<List<ContinueItem>>((ref) {
  final started = ref.watch(startedEpisodesProvider).value;
  final podcasts = ref.watch(homePodcastsProvider).value;
  if (started == null || podcasts == null) return const [];
  return continueListening(
    started,
    podcasts,
    localFiles: ref.watch(localFilesProvider).value ?? const [],
  );
});

/// The in-app playback message, including a stream stalled without an error.
/// Never turns the stall into an engine or media-session failure.
final playbackNoticeProvider = Provider.autoDispose<Object?>((ref) {
  final state = ref.watch(playbackStateProvider).value;
  if (state == null) return null;
  final error = state.error;
  if (error != null) return error;
  if (state.stalled &&
      !state.waitingForNetwork &&
      ref.watch(networkTypeProvider).value == NetworkType.none) {
    return const AudioConnectionLost();
  }
  return null;
});

/// The current playback state, [PlaybackState.idle] before anything plays.
final playbackStateProvider = StreamProvider<PlaybackState>((ref) async* {
  ref.watch(listeningProgressProvider);
  ref.watch(listeningHistoryRecorderProvider);
  ref.watch(listeningStatsAccumulatorProvider);
  ref.watch(playbackSettingsSyncProvider);
  ref.watch(queueAdvancerProvider);
  final player = ref.watch(episodePlayerProvider);
  yield player.state;
  yield* player.states;
});

/// [playbackStateProvider] without its progress: [PlaybackState.position],
/// `skipped` and `trimmed` are always zero here. It notifies only when
/// something else changes, so a widget that does not show the position is
/// not rebuilt by the position ticks (about 5 Hz). What shows the position
/// watches [playbackPositionProvider] (or selects from
/// [playbackStateProvider]) in a small leaf widget.
final playbackStructureProvider = Provider<PlaybackState>((ref) {
  return ref
      .watch(
        playbackStateProvider.select(
          (s) => _PlaybackStructure(
            (s.value ?? PlaybackState.idle).withoutProgress(),
          ),
        ),
      )
      .state;
});

/// The playback position alone: notifies at every tick.
final playbackPositionProvider = Provider<Duration>(
  (ref) => ref.watch(
    playbackStateProvider.select((s) => s.value?.position ?? Duration.zero),
  ),
);

/// A [PlaybackState.withoutProgress] state compared by [sameStructure], the
/// key that lets [playbackStructureProvider] skip progress-only changes.
class _PlaybackStructure {
  const _PlaybackStructure(this.state);

  final PlaybackState state;

  @override
  bool operator ==(Object other) =>
      other is _PlaybackStructure && state.sameStructure(other.state);

  @override
  int get hashCode => Object.hash(state.episode, state.loadId, state.playing);
}

/// Called when the user taps an episode of [podcast]: starts playing it. A
/// queued episode leaves the queue; the episode it interrupts is not queued.
final episodeTapProvider = Provider<void Function(Podcast, Episode)>((ref) {
  ref.watch(listeningProgressProvider);
  ref.watch(listeningHistoryRecorderProvider);
  ref.watch(listeningStatsAccumulatorProvider);
  ref.watch(playbackSettingsSyncProvider);
  final advancer = ref.watch(queueAdvancerProvider);
  return (podcast, episode) => unawaited(advancer.playNow(podcast, episode));
});

/// Called when the user taps a radio station: plays it live, replacing the
/// loaded item (D52). The Up Next queue is not touched, and the episode it
/// interrupts keeps its position and is not queued.
final stationTapProvider = Provider<void Function(RadioStation)>((ref) {
  ref.watch(listeningProgressProvider);
  ref.watch(listeningHistoryRecorderProvider);
  ref.watch(listeningStatsAccumulatorProvider);
  ref.watch(playbackSettingsSyncProvider);
  ref.watch(queueAdvancerProvider);
  final player = ref.watch(episodePlayerProvider);
  return (station) => unawaited(player.playStation(station));
});

/// Called when the user taps a time in the episode notes and that episode is
/// not the loaded one: plays it starting at that time (see
/// [QueueAdvancer.playFrom]).
final episodePlayFromProvider =
    Provider<void Function(Podcast, Episode, Duration)>((ref) {
      ref.watch(listeningProgressProvider);
      ref.watch(listeningHistoryRecorderProvider);
      ref.watch(listeningStatsAccumulatorProvider);
      ref.watch(playbackSettingsSyncProvider);
      final advancer = ref.watch(queueAdvancerProvider);
      return (podcast, episode, position) =>
          unawaited(advancer.playFrom(podcast, episode, position));
    });

/// A [TranscriptIndex] that resolves the real one on first use.
class _LazyTranscriptIndex implements TranscriptIndex {
  _LazyTranscriptIndex(this._resolve);

  final TranscriptIndex Function() _resolve;
  late final TranscriptIndex _index = _resolve();

  @override
  Future<void> replace(
    Uri feedUrl,
    String guid,
    Transcript transcript, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  }) => _index.replace(feedUrl, guid, transcript, source: source, stamp: stamp);

  @override
  Future<TranscriptIndexEntry?> entry(Uri feedUrl, String guid) =>
      _index.entry(feedUrl, guid);

  @override
  Future<void> removeGenerated(Uri feedUrl, String guid) =>
      _index.removeGenerated(feedUrl, guid);

  @override
  Future<void> markOpened(Uri feedUrl, String guid) =>
      _index.markOpened(feedUrl, guid);
}

/// A [GeneratedTranscriptLedger] that resolves the real one on first use.
class _LazyLedger implements GeneratedTranscriptLedger {
  _LazyLedger(this._resolve);

  final GeneratedTranscriptLedger Function() _resolve;
  late final GeneratedTranscriptLedger _ledger = _resolve();

  @override
  Future<void> recordSaved(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  }) =>
      _ledger.recordSaved(feedUrl, guid, vtt, language: language, model: model);

  @override
  Future<void> recordDeleted(Uri feedUrl, String guid) =>
      _ledger.recordDeleted(feedUrl, guid);

  @override
  Future<void> recordAllDeleted(List<(Uri, String)> episodes) =>
      _ledger.recordAllDeleted(episodes);

  @override
  Future<Set<String>> recordedIds() => _ledger.recordedIds();

  @override
  Future<void> recordExisting(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
    DateTime? created,
  }) => _ledger.recordExisting(
    feedUrl,
    guid,
    vtt,
    language: language,
    model: model,
    created: created,
  );
}

/// A [HistoryRepository] that resolves the real one on first use.
class _LazyHistoryRepository implements HistoryRepository {
  _LazyHistoryRepository(this._resolve);

  final HistoryRepository Function() _resolve;
  late final HistoryRepository _repository = _resolve();

  @override
  Stream<List<HistoryEntry>> watch() => _repository.watch();

  @override
  Future<void> record(Podcast podcast, Episode episode, {Duration? duration}) =>
      _repository.record(podcast, episode, duration: duration);

  @override
  Future<void> remove(Uri feedUrl, String guid) =>
      _repository.remove(feedUrl, guid);

  @override
  Future<int> clear() => _repository.clear();
}

/// A [ListeningStatsRepository] that resolves the real one on first use.
class _LazyListeningStatsRepository implements ListeningStatsRepository {
  _LazyListeningStatsRepository(this._resolve);

  final ListeningStatsRepository Function() _resolve;
  late final ListeningStatsRepository _repository = _resolve();

  @override
  Future<void> add(Iterable<StatsIncrement> increments) =>
      _repository.add(increments);

  @override
  Stream<ListeningStats> watch(
    StatsRange range, {
    StatsBucket bucket = StatsBucket.day,
  }) => _repository.watch(range, bucket: bucket);
}

/// [AppearanceRepository] in the local `settings` table under
/// [LocalSettings.themeMode] (not in `SyncedSettings.keys`: never synced).
class _SystemAppearance implements AppearanceRepository {
  const _SystemAppearance();

  @override
  Stream<AppearanceMode> watch() => Stream.value(AppearanceMode.system);

  @override
  Future<void> set(AppearanceMode mode) async {}
}

/// The appearance stored in the device's settings table (`theme_mode`).
class SettingsAppearanceRepository implements AppearanceRepository {
  SettingsAppearanceRepository(this._db, this._current);

  /// Reads the stored mode once (bootstrap, before the first frame).
  static Future<SettingsAppearanceRepository> load(AppDatabase db) async {
    final row = await (db.select(
      db.settings,
    )..where((s) => s.key.equals(LocalSettings.themeMode))).getSingleOrNull();
    return SettingsAppearanceRepository(db, AppearanceMode.parse(row?.value));
  }

  final AppDatabase _db;

  /// Only this repository writes the key (it never syncs and the
  /// background worker never touches it), so the value is kept in memory
  /// and changes are announced here: the app root watches this from the
  /// first frame without any database query.
  AppearanceMode _current;
  final _changes = StreamController<AppearanceMode>.broadcast();

  @override
  Stream<AppearanceMode> watch() {
    late final StreamController<AppearanceMode> out;
    StreamSubscription<AppearanceMode>? sub;
    out = StreamController<AppearanceMode>(
      onListen: () {
        out.add(_current);
        sub = _changes.stream.listen(out.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<void> set(AppearanceMode mode) async {
    _current = mode;
    _changes.add(mode);
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: LocalSettings.themeMode,
            value: mode.name,
          ),
        );
  }
}

class _StandardThemeChoice implements ThemeChoiceRepository {
  const _StandardThemeChoice();

  @override
  Stream<String> watch() => Stream.value(defaultThemeId);

  @override
  Future<void> set(String id) async {}
}

/// The theme id stored in the device's settings table (`theme_id`), kept in
/// memory like [SettingsAppearanceRepository]. A missing value is the
/// standard theme.
class SettingsThemeChoiceRepository implements ThemeChoiceRepository {
  SettingsThemeChoiceRepository(this._db, this._current);

  /// Reads the stored id once (bootstrap, before the first frame).
  static Future<SettingsThemeChoiceRepository> load(AppDatabase db) async {
    final row = await (db.select(
      db.settings,
    )..where((s) => s.key.equals(LocalSettings.themeId))).getSingleOrNull();
    return SettingsThemeChoiceRepository(db, row?.value ?? defaultThemeId);
  }

  final AppDatabase _db;
  String _current;
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> watch() {
    late final StreamController<String> out;
    StreamSubscription<String>? sub;
    out = StreamController<String>(
      onListen: () {
        out.add(_current);
        sub = _changes.stream.listen(out.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<void> set(String id) async {
    _current = id;
    _changes.add(id);
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: LocalSettings.themeId, value: id),
        );
  }
}

/// [RecentSearchesRepository] in the local `settings` table, as a JSON list
/// under [LocalSettings.recentSearches]. That key is not in
/// `SyncedSettings.keys`, so it never leaves the device.
class _SettingsRecentSearches implements RecentSearchesRepository {
  _SettingsRecentSearches(this._db);

  final AppDatabase _db;

  @override
  Stream<List<String>> watch() {
    final query = _db.select(_db.settings)
      ..where((s) => s.key.equals(LocalSettings.recentSearches));
    return query.watchSingleOrNull().map((row) => _decode(row?.value));
  }

  static List<String> _decode(String? value) {
    if (value == null) return const [];
    try {
      final decoded = jsonDecode(value);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is String) item,
      ].take(maxRecentSearches).toList();
    } on FormatException {
      return const [];
    }
  }

  Future<List<String>> _read() async {
    final row =
        await (_db.select(_db.settings)
              ..where((s) => s.key.equals(LocalSettings.recentSearches)))
            .getSingleOrNull();
    return _decode(row?.value);
  }

  Future<void> _write(List<String> recents) async {
    if (recents.isEmpty) {
      await (_db.delete(
        _db.settings,
      )..where((s) => s.key.equals(LocalSettings.recentSearches))).go();
      return;
    }
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: LocalSettings.recentSearches,
            value: jsonEncode(recents),
          ),
        );
  }

  @override
  Future<void> add(String query) async =>
      _write(withRecentSearch(await _read(), query));

  @override
  Future<void> remove(String query) async =>
      _write(withoutRecentSearch(await _read(), query));

  @override
  Future<void> clear() => _write(const []);
}

// --- bookmarks (S4) ---------------------------------------------------------------

/// The bookmarks, synced (S18).
final bookmarkRepositoryProvider = Provider<BookmarkRepository>(
  (ref) => DriftBookmarkRepository(ref.watch(databaseProvider)),
);

/// The bookmarks of one episode (feed URL, GUID) by position.
final episodeBookmarksProvider =
    StreamProvider.family<List<Bookmark>, (Uri, String)>(
      (ref, episode) => ref
          .watch(bookmarkRepositoryProvider)
          .watchForEpisode(episode.$1, episode.$2),
    );

/// Every bookmark, newest first; the argument is the search text for the
/// notes ('' for all).
final allBookmarksProvider = StreamProvider.family<List<Bookmark>, String>(
  (ref, query) => ref.watch(bookmarkRepositoryProvider).watchAll(query: query),
);

/// Bookmarks the playing moment (the player button and the system control).
/// Null when nothing is loaded; throws [InvalidBookmarkException] for a value
/// the server refuses.
final bookmarkNowProvider = Provider<Future<Bookmark?> Function()>((ref) {
  final player = ref.watch(episodePlayerProvider);
  final repository = ref.watch(bookmarkRepositoryProvider);
  return () => bookmarkNow(player, repository);
});

/// Plays [episode] from a bookmarked moment: seeks when it is the loaded
/// episode, else plays it from there (the path of the times in the notes).
final playMomentProvider = Provider<void Function(Podcast, Episode, Duration)>((
  ref,
) {
  final playFrom = ref.watch(episodePlayFromProvider);
  return (podcast, episode, position) {
    final loaded = ref.read(playbackStateProvider).value;
    final loadedPodcast = loaded?.podcast;
    if (loaded?.episode?.guid == episode.guid &&
        loadedPodcast != null &&
        normalizeFeedUrl(loadedPodcast.feedUrl) ==
            normalizeFeedUrl(podcast.feedUrl)) {
      unawaited(ref.read(episodePlayerProvider).seek(position));
    } else {
      playFrom(podcast, episode, position);
    }
  };
});

// --- favourite radio stations (live radio, D52) ----------------------------------

/// The favourite radio stations, synced as the `radio_favourite` kind.
final radioFavouritesRepositoryProvider = Provider<RadioFavouritesRepository>(
  (ref) => DriftRadioFavouritesRepository(ref.watch(databaseProvider)),
);

/// The favourite stations in the user's order.
final radioFavouritesProvider = StreamProvider<List<FavouriteStation>>(
  (ref) => ref.watch(radioFavouritesRepositoryProvider).watchAll(),
);

/// The ids of the favourite stations, for a favourite toggle.
final radioFavouriteIdsProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(radioFavouritesRepositoryProvider).watchIds(),
);

// --- folders (D24) ---------------------------------------------------------------

/// The folders and the folder of each podcast, synced.
final folderRepositoryProvider = Provider<FolderRepository>(
  (ref) => DriftFolderRepository(ref.watch(databaseProvider)),
);

/// The folders that were not deleted, in manual order.
final foldersProvider = StreamProvider<List<Folder>>(
  (ref) => ref.watch(folderRepositoryProvider).watchAll(),
);

/// The folder of each podcast: normalized feed URL to folder id, only for
/// folders that exist (a podcast without an entry is loose).
final folderMembershipsProvider = StreamProvider<Map<String, String>>(
  (ref) => ref.watch(folderRepositoryProvider).watchMemberships(),
);

/// A folder with the subscribed podcasts in it (by title).
class FolderEntry {
  const FolderEntry(this.folder, this.podcasts);

  final Folder folder;
  final List<Podcast> podcasts;
}

/// The Library as folders first, then the podcasts in no folder.
class LibraryLayout {
  const LibraryLayout({required this.folders, required this.loose});

  /// Every folder, in manual order, empty ones included.
  final List<FolderEntry> folders;

  /// The subscribed podcasts that are in no (existing) folder, by title.
  final List<Podcast> loose;
}

/// [LibraryLayout] from the subscriptions, the folders and the memberships.
final libraryLayoutProvider = Provider<LibraryLayout>((ref) {
  final podcasts = ref.watch(subscriptionsProvider).value ?? const <Podcast>[];
  final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
  final memberships =
      ref.watch(folderMembershipsProvider).value ?? const <String, String>{};
  final byFolder = <String, List<Podcast>>{};
  final loose = <Podcast>[];
  final known = {for (final f in folders) f.id};
  for (final p in podcasts) {
    final id = memberships[normalizeFeedUrl(p.feedUrl).toString()];
    if (id != null && known.contains(id)) {
      (byFolder[id] ??= []).add(p);
    } else {
      loose.add(p);
    }
  }
  return LibraryLayout(
    folders: [
      for (final f in folders) FolderEntry(f, byFolder[f.id] ?? const []),
    ],
    loose: loose,
  );
});

/// The first value of [stream] (the current state of a watched source),
/// without waiting for the subscription to finish cancelling.
Future<T> _current<T>(Stream<T> stream) {
  final done = Completer<T>();
  late final StreamSubscription<T> subscription;
  subscription = stream.listen(
    (value) {
      if (!done.isCompleted) done.complete(value);
      unawaited(subscription.cancel());
    },
    onError: (Object error, StackTrace stack) {
      if (!done.isCompleted) done.completeError(error, stack);
      unawaited(subscription.cancel());
    },
    onDone: () {
      if (!done.isCompleted) done.completeError(StateError('no value'));
    },
  );
  return done.future;
}

/// The played, started (a saved position) and archived episodes, by episode
/// (the part of the states the folder cards and the lists read; it changes only
/// when one of those does, not with every saved position).
final folderStatesProvider = Provider<Map<EpisodeRef, EpisodeState>>(
  (ref) => ref.watch(_listStatesProvider).value?.map ?? const {},
);

/// Adds the new episodes of the folder with the given id (the ones its card
/// counts: see [folderPlayNewPicks]) to the end of Up Next and returns how
/// many were added; an unknown folder adds none. Uses [smartListClockProvider].
final folderPlayNewProvider = Provider<Future<int> Function(String)>((ref) {
  return (id) async {
    final entry = ref
        .read(libraryLayoutProvider)
        .folders
        .where((e) => e.folder.id == id)
        .firstOrNull;
    if (entry == null) return 0;
    final states = await _current(
      ref.read(episodeStateRepositoryProvider).watchAll(),
    );
    final queued = {
      for (final q in await _current(ref.read(queueRepositoryProvider).watch()))
        EpisodeRef(q.podcast.feedUrl, q.episode.guid),
    };
    final advancer = ref.read(queueAdvancerProvider);
    var added = 0;
    for (final pick in folderPlayNewPicks(
      entry.podcasts,
      states: states,
      queued: queued,
      now: ref.read(smartListClockProvider)(),
    )) {
      if (await advancer.queueLast(pick.podcast, pick.episode)) added++;
    }
    return added;
  };
});

// --- smart lists (S2, S3) -------------------------------------------------------

/// The smart lists, synced (S18).
final smartListRepositoryProvider = Provider<SmartListRepository>(
  (ref) => DriftSmartListRepository(ref.watch(databaseProvider)),
);

/// The lists that were not deleted, by name.
final smartListsProvider = StreamProvider<List<SmartList>>(
  (ref) => ref.watch(smartListRepositoryProvider).watchAll(),
);

/// The state of every episode (archived included), for evaluating lists.
final allEpisodeStatesProvider = StreamProvider<Map<EpisodeRef, EpisodeState>>(
  (ref) => ref.watch(episodeStateRepositoryProvider).watchAll(),
);

/// The clock lists are evaluated against (`published_within_days`); tests
/// override it.
final smartListClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Called once per list evaluation (tests count them to prove that a change
/// the lists do not depend on, such as a saved position, evaluates nothing).
final smartListEvaluationHookProvider = Provider<void Function()>(
  (ref) => () {},
);

/// The part of the episode states a list can see: played, started (a saved
/// position of a not played episode) and archived. Equal when those are equal,
/// so a position save during playback (which changes only the position) does
/// not re-evaluate any list.
class _ListStates {
  _ListStates(Map<EpisodeRef, EpisodeState> all)
    : map = {
        for (final e in all.entries)
          if (e.value.played ||
              e.value.archived ||
              e.value.position > Duration.zero)
            e.key: EpisodeState(
              played: e.value.played,
              archived: e.value.archived,
              position: !e.value.played && e.value.position > Duration.zero
                  ? const Duration(milliseconds: 1)
                  : Duration.zero,
            ),
      };

  final Map<EpisodeRef, EpisodeState> map;

  @override
  bool operator ==(Object other) =>
      other is _ListStates && mapEquals(other.map, map);

  @override
  int get hashCode => map.length;
}

/// The completed downloads (progress of a running one is not the lists'
/// business). Equal when the same episodes are downloaded.
class _CompletedDownloads {
  _CompletedDownloads(Iterable<EpisodeDownload> all)
    : list = [
        for (final d in all)
          if (d.status == DownloadStatus.downloaded) d,
      ],
      _refs = {
        for (final d in all)
          if (d.status == DownloadStatus.downloaded)
            EpisodeRef(d.feedUrl, d.guid),
      };

  final List<EpisodeDownload> list;
  final Set<EpisodeRef> _refs;

  @override
  bool operator ==(Object other) =>
      other is _CompletedDownloads && setEquals(other._refs, _refs);

  @override
  int get hashCode => _refs.length;
}

final _listStatesProvider = Provider<AsyncValue<_ListStates>>(
  (ref) => ref.watch(allEpisodeStatesProvider).whenData(_ListStates.new),
);

/// The played / started / archived part of every episode state, for the new
/// episodes of Home (a started episode has a position of 1 ms): null while
/// loading. Not rebuilt on a position save during playback.
final newEpisodeStatesProvider = Provider<Map<EpisodeRef, EpisodeState>?>(
  (ref) => ref.watch(_listStatesProvider).value?.map,
);

/// The clock of the Home tab (date line, new episodes window, week of the
/// statistics summary); tests override it.
final homeClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The clock of the Library tab (date line, new-episode dots, relative dates
/// of the all-podcasts rows) when the screen has none; tests override it.
final libraryClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The local date (midnight) of [homeClockProvider]'s time, renewed at the next
/// local midnight (a timer) and when the app resumes (`RefreshOnResume` calls
/// [LocalDayNotifier.renew]; a suspended app runs no timer).
/// [subscriptionsProvider] watches it, so every screen that computes
/// day-dependent content (date line, new-episode dots and groups, relative
/// dates) at build time from the subscriptions is rebuilt on a day change,
/// though a feed refresh that changes nothing shown no longer emits.
final localDayProvider = NotifierProvider<LocalDayNotifier, DateTime>(
  LocalDayNotifier.new,
);

class LocalDayNotifier extends Notifier<DateTime> {
  Timer? _timer;

  DateTime _today() {
    final now = ref.read(homeClockProvider)();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  DateTime build() {
    ref.onDispose(() => _timer?.cancel());
    final today = _today();
    _schedule(today);
    return today;
  }

  void _schedule(DateTime today) {
    _timer?.cancel();
    final next = DateTime(today.year, today.month, today.day + 1);
    final wait = next.difference(ref.read(homeClockProvider)());
    _timer = Timer(wait.isNegative ? Duration.zero : wait, renew);
  }

  /// Takes the clock's date; fires early or on resume, it just reschedules.
  void renew() {
    final today = _today();
    if (today != state) state = today;
    _schedule(today);
  }
}

final _completedDownloadsProvider = Provider<AsyncValue<_CompletedDownloads>>(
  (ref) => ref.watch(downloadsProvider).whenData(_CompletedDownloads.new),
);

/// What an evaluation needs: the subscribed podcasts' episodes, the list
/// relevant part of their states and the completed downloads. Loading until
/// every source has emitted once.
class SmartListInputs {
  SmartListInputs._(
    this._podcasts,
    this._states,
    this._downloads,
    this.folderOf,
  ) : episodes = [
        for (final podcast in _podcasts)
          for (final episode in podcast.episodes)
            SmartListEpisode(podcast, episode),
      ];

  final List<Podcast> _podcasts;
  final _ListStates _states;
  final _CompletedDownloads _downloads;

  /// The candidates, in subscription order.
  final List<SmartListEpisode> episodes;

  /// The folder of each podcast (see [folderMembershipsProvider]).
  final Map<String, String> folderOf;

  Map<EpisodeRef, EpisodeState> get states => _states.map;
  List<EpisodeDownload> get downloads => _downloads.list;

  /// Same inputs: the same podcast list value and equal states and downloads.
  @override
  bool operator ==(Object other) =>
      other is SmartListInputs &&
      identical(other._podcasts, _podcasts) &&
      other._states == _states &&
      other._downloads == _downloads &&
      mapEquals(other.folderOf, folderOf);

  @override
  int get hashCode =>
      Object.hash(identityHashCode(_podcasts), _states.map.length);
}

/// The inputs of every list evaluation. A new value only when something a
/// list depends on changed (podcasts and episodes, played / started /
/// archived, completed downloads).
final smartListInputsProvider = Provider<AsyncValue<SmartListInputs>>((ref) {
  final podcasts = ref.watch(subscriptionsProvider);
  final states = ref.watch(_listStatesProvider);
  final downloads = ref.watch(_completedDownloadsProvider);
  for (final source in <AsyncValue<Object?>>[podcasts, states, downloads]) {
    if (source.hasError && !source.hasValue) {
      return AsyncError(source.error!, source.stackTrace!);
    }
  }
  final p = podcasts.value;
  final s = states.value;
  final d = downloads.value;
  if (p == null || s == null || d == null) return const AsyncLoading();
  // Not waited for: a list without a folder filter does not need it, and the
  // lists that have one are re-evaluated when the memberships arrive.
  final folderOf = ref.watch(folderMembershipsProvider).value ?? const {};
  return AsyncData(SmartListInputs._(p, s, d, folderOf));
});

List<SmartListEpisode> _evaluate(
  SmartListDefinition definition,
  SmartListInputs inputs,
  DateTime now,
  void Function() onEvaluate,
) {
  onEvaluate();
  return evaluateSmartList(
    definition,
    episodes: inputs.episodes,
    states: inputs.states,
    archived: {
      for (final e in inputs.states.entries)
        if (e.value.archived) e.key,
    },
    downloads: inputs.downloads,
    folderOf: inputs.folderOf,
    now: now,
  );
}

/// The evaluation of every list, once per change of the lists or the inputs.
final _smartListEvaluationsProvider =
    Provider<AsyncValue<Map<String, List<SmartListEpisode>>>>((ref) {
      final lists = ref.watch(smartListsProvider);
      final inputs = ref.watch(smartListInputsProvider);
      final now = ref.watch(smartListClockProvider)();
      final hook = ref.watch(smartListEvaluationHookProvider);
      if (lists.hasError && !lists.hasValue) {
        return AsyncError(lists.error!, lists.stackTrace!);
      }
      final all = lists.value;
      if (all == null) return const AsyncLoading();
      if (all.isEmpty) return const AsyncData({});
      return inputs.whenData(
        (i) => {
          for (final l in all) l.id: _evaluate(l.definition, i, now, hook),
        },
      );
    });

/// The episodes of one list in order, live: re-evaluated when the list, the
/// podcasts' episodes, a played, started or archived flag, or a completed
/// download changes (not when only a position moves). An unknown or deleted
/// id has none. Loading until the sources have emitted.
final smartListEpisodesProvider =
    Provider.family<AsyncValue<List<SmartListEpisode>>, String>(
      (ref, id) => ref
          .watch(_smartListEvaluationsProvider)
          .whenData((all) => all[id] ?? const []),
    );

/// How many episodes each list has now, by list id.
final smartListCountsProvider = Provider<AsyncValue<Map<String, int>>>(
  (ref) => ref
      .watch(_smartListEvaluationsProvider)
      .whenData((all) => {for (final e in all.entries) e.key: e.value.length}),
);

/// The count of a list and the total length of its episodes (`unknown` of
/// them have no length, so the total is a lower bound).
typedef SmartListTotals = ({int count, Duration total, int unknown});

/// Count and total length of each list, by list id.
final smartListTotalsProvider =
    Provider<AsyncValue<Map<String, SmartListTotals>>>(
      (ref) => ref
          .watch(_smartListEvaluationsProvider)
          .whenData(
            (all) => {for (final e in all.entries) e.key: totalsOf(e.value)},
          ),
    );

/// The count and total length of [episodes].
SmartListTotals totalsOf(List<SmartListEpisode> episodes) {
  var total = Duration.zero;
  var unknown = 0;
  for (final e in episodes) {
    final d = e.episode.duration;
    if (d == null || d <= Duration.zero) {
      unknown++;
    } else {
      total += d;
    }
  }
  return (count: episodes.length, total: total, unknown: unknown);
}

/// How many episodes a definition would match now (the editor's live
/// preview); the definition is not stored.
final smartListPreviewProvider = Provider.autoDispose
    .family<AsyncValue<int>, SmartListDefinition>((ref, definition) {
      final inputs = ref.watch(smartListInputsProvider);
      final now = ref.watch(smartListClockProvider)();
      final hook = ref.watch(smartListEvaluationHookProvider);
      return inputs.whenData((i) => _evaluate(definition, i, now, hook).length);
    });

/// Submits feeds added by link to the open podcast index (S5). Signed out, or
/// in a build without a server, it never sends anything.
final feedSubmitterProvider = Provider<FeedSubmitter>((ref) {
  final api = ref.watch(accountApiProvider);
  final session = ref.watch(authSessionProvider);
  final credentials = ref.watch(credentialStoreProvider);
  return FeedSubmitter(
    accessToken: () async {
      if (api == null || session == null) return null;
      try {
        return await session.accessToken();
      } on AccountException {
        return null;
      }
    },
    hasStoredCredentials: (feedUrl) async {
      try {
        return await credentials.read(feedUrl) != null;
      } on Object {
        return true;
      }
    },
    send: (token, feedUrl) => api!.submitPodcast(token, feedUrl),
    log: debugPrint,
  );
});

/// The platform side of the icon shortcuts; overridden in `main` with the
/// `quick_actions` plugin, so tests and desktop never touch a channel.
final shortcutPlatformProvider = Provider<ShortcutPlatform>(
  (ref) => const NoShortcutPlatform(),
);

/// Siri and the Shortcuts app (iOS App Intents); overridden in `main` on iOS.
final intentsShortcutSourceProvider = Provider<IntentsShortcutSource>(
  (ref) => const NoIntentsShortcutSource(),
);

/// The system window controls (iPadOS 26); overridden in `main` on iOS.
final windowControlsSourceProvider = Provider<WindowControlsSource>(
  (ref) => const NoWindowControlsSource(),
);

/// The extra top inset the window controls need, in logical points (0 when
/// none). Applied app-wide by `WindowControlsInset`.
final windowControlsInsetProvider =
    NotifierProvider<WindowControlsInsetNotifier, double>(
      WindowControlsInsetNotifier.new,
    );

class WindowControlsInsetNotifier extends Notifier<double> {
  @override
  double build() {
    final source = ref.watch(windowControlsSourceProvider);
    var alive = true;
    ref.onDispose(() => alive = false);
    source.listen((inset) {
      if (alive) state = inset;
    });
    source.current().then((inset) {
      if (alive) state = inset;
    }, onError: (_) {});
    return 0;
  }
}

/// The one entry point of every shortcut source (D29); the shell attaches
/// when it is built.
final shortcutDispatcherProvider = Provider<ShortcutDispatcher>(
  (ref) => ShortcutDispatcher(),
);

/// Which platform services run here; tests override it to turn one on.
final platformServicesProvider = Provider<PlatformServices>(
  (ref) => currentPlatformServices,
);

/// Bumped to ask the Search tab to focus its field (the Search shortcut).
final searchFocusRequestProvider = NotifierProvider<SearchFocusRequest, int>(
  SearchFocusRequest.new,
);

class SearchFocusRequest extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

/// The text of the unified title bar's search field (macOS, T3d), shared with
/// the Search destination, which searches it in place (and hides its own
/// field while the bar is there). Either side writes it; the other follows.
/// [SearchInput.submits] counts Enter presses in the bar.
final searchInputProvider = NotifierProvider<SearchInputNotifier, SearchInput>(
  SearchInputNotifier.new,
);

@immutable
class SearchInput {
  const SearchInput({this.text = '', this.submits = 0});

  final String text;
  final int submits;

  @override
  bool operator ==(Object other) =>
      other is SearchInput && other.text == text && other.submits == submits;

  @override
  int get hashCode => Object.hash(text, submits);
}

class SearchInputNotifier extends Notifier<SearchInput> {
  @override
  SearchInput build() => const SearchInput();

  void setText(String text) =>
      state = SearchInput(text: text, submits: state.submits);

  void submit() =>
      state = SearchInput(text: state.text, submits: state.submits + 1);
}

/// The native desktop window (macOS, T3b); null where there is none (the
/// default, and every other platform), so nothing calls a channel.
final desktopWindowProvider = Provider<DesktopWindow?>((ref) => null);

/// Whether the window is kept above the others (player-only, macOS only).
final keepOnTopProvider = NotifierProvider<KeepOnTop, bool>(KeepOnTop.new);

class KeepOnTop extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() {
    state = !state;
    unawaited(ref.read(desktopWindowProvider)?.setAlwaysOnTop(state));
  }

  /// Always tells the window (so it is never left floating).
  void turnOff() {
    state = false;
    unawaited(ref.read(desktopWindowProvider)?.setAlwaysOnTop(false));
  }
}

/// Whether the shell shows the player-only layout (S6, T2e): shell state for
/// the session, never persisted. The shell leaves it when nothing is loaded.
final playerOnlyModeProvider = NotifierProvider<PlayerOnlyMode, bool>(
  PlayerOnlyMode.new,
);

class PlayerOnlyMode extends Notifier<bool> {
  @override
  bool build() => false;

  /// Enters the mode; on desktop the window shrinks to the player.
  void enter() {
    if (state) return;
    state = true;
    unawaited(ref.read(desktopWindowProvider)?.setPlayerOnly(true));
  }

  /// Leaves the mode; the window gets its frame back and stops being on top.
  void exit() {
    if (!state) return;
    state = false;
    ref.read(keepOnTopProvider.notifier).turnOff();
    unawaited(ref.read(desktopWindowProvider)?.setPlayerOnly(false));
  }
}

// --- discovery: recommendations, people, highlights (D22 phase 4) --------------

/// What the stored feeds say about recommendations, people and highlights;
/// local only, never synced.
final discoveryRepositoryProvider = Provider<DiscoveryRepository>(
  (ref) => DriftDiscoveryRepository(ref.watch(databaseProvider)),
);

/// The shows the creator of a podcast recommends.
final podrollProvider = StreamProvider.family<List<PodrollItem>, Uri>(
  (ref, feed) => ref.watch(discoveryRepositoryProvider).watchPodroll(feed),
);

/// The people of a podcast.
final podcastPeopleProvider = StreamProvider.family<List<Person>, Uri>(
  (ref, feed) =>
      ref.watch(discoveryRepositoryProvider).watchPodcastPeople(feed),
);

/// The people of an episode (feed URL, GUID).
final episodePeopleProvider =
    StreamProvider.family<List<Person>, (Uri, String)>(
      (ref, episode) => ref
          .watch(discoveryRepositoryProvider)
          .watchEpisodePeople(episode.$1, episode.$2),
    );

/// The highlight clips of an episode (feed URL, GUID).
final episodeSoundbitesProvider =
    StreamProvider.family<List<Soundbite>, (Uri, String)>(
      (ref, episode) => ref
          .watch(discoveryRepositoryProvider)
          .watchSoundbites(episode.$1, episode.$2),
    );

/// Where a person is found in the followed podcasts.
final personMatchProvider = StreamProvider.family<PersonMatch, Person>(
  (ref, person) => ref.watch(discoveryRepositoryProvider).watchPerson(person),
);

/// Plays highlight clips: the episode from the clip's start, paused when its
/// length has played.
final clipControllerProvider = Provider<ClipController>((ref) {
  final player = ref.watch(episodePlayerProvider);
  final controller = ClipController(
    player,
    states: () => ref.read(episodeStateRepositoryProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// The clip playing now; null when none.
final activeClipProvider = StreamProvider<ActiveClip?>((ref) async* {
  final controller = ref.watch(clipControllerProvider);
  yield controller.active;
  yield* controller.changes;
});
