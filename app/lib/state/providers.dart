import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/app_info.dart';
import '../data/account/account_api.dart';
import '../data/account/auth_session.dart';
import '../data/account/device_name.dart';
import '../data/account/secure_account_token_store.dart';
import '../data/account/server_account_repository.dart';
import '../data/background/local_notifications_notifier.dart';
import '../data/chapters/chapters_service.dart';
import '../data/chapters/companion_http.dart';
import '../data/credentials/secure_credential_store.dart';
import '../data/feed/feed_fetcher.dart';
import '../data/opml/platform_opml_files.dart';
import '../data/search/fallback_search_repository.dart';
import '../data/search/itunes_search_repository.dart';
import '../data/search/server_search_repository.dart';
import '../data/sync/sync_engine.dart';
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
import '../data/database/drift_smart_list_repository.dart';
import '../data/database/sync_keys.dart' show LocalSettings;
import '../data/downloads/background_downloader.dart';
import '../data/downloads/drift_auto_downloader.dart';
import '../data/downloads/drift_download_manager.dart';
import '../data/network/connectivity_network_status.dart';
import '../data/player/episode_audio_handler.dart';
import '../data/player/just_audio_episode_player.dart';
import '../data/player/listening_progress_tracker.dart';
import '../domain/account_repository.dart';
import '../domain/account_token_store.dart';
import '../domain/auto_downloader.dart';
import '../domain/background_refresh.dart';
import '../domain/chapter.dart';
import '../domain/continue_listening.dart';
import '../domain/credential_store.dart';
import '../domain/delete_after_listening.dart';
import '../domain/download.dart';
import '../domain/download_manager.dart';
import '../domain/downloader.dart';
import '../domain/episode_player.dart';
import '../domain/episode_state_repository.dart';
import '../domain/feed_refresh.dart';
import '../domain/listening_history_recorder.dart';
import '../domain/listening_stats_accumulator.dart';
import '../domain/network_status.dart';
import '../domain/opml_files.dart';
import '../domain/playback_settings.dart';
import '../domain/podcast_playback_settings.dart';
import '../domain/podcast.dart';
import '../domain/podcast_download_settings.dart';
import '../domain/podcast_repository.dart';
import '../domain/queue_advancer.dart';
import '../domain/appearance_mode.dart';
import '../domain/recent_searches.dart';
import '../domain/queue_repository.dart';
import '../domain/search_repository.dart';
import '../domain/sleep_timer.dart';
import '../domain/sync.dart';
import '../domain/transcript.dart';
import 'chapter_downloads.dart';
import 'feed_refresh_controller.dart';
import 'sync_controller.dart';

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final feedFetcherProvider = Provider<FeedFetcher>(
  (ref) =>
      FeedFetcher(client: ref.watch(httpClientProvider), userAgent: userAgent),
);

/// Podcast search: our server when `BLACKHOLECAST_API_URL` is set, with
/// iTunes as fallback (S8).
final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  final client = ref.watch(httpClientProvider);
  final server = Uri.tryParse(searchApiUrl.trim());
  return FallbackSearchRepository(
    primary: server == null || server.host.isEmpty
        ? null
        : ServerSearchRepository(
            baseUrl: server,
            client: client,
            userAgent: userAgent,
            appToken: searchAppToken,
          ),
    fallback: ItunesSearchRepository(client: client, userAgent: userAgent),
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
    client: ref.watch(httpClientProvider),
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
  return SyncEngine(
    db: ref.watch(databaseProvider),
    transport: api,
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

/// Starts feed refreshes (app start, resume, pull-to-refresh). After each
/// foreground refresh the auto-downloader looks for new episodes (S11).
final feedRefreshControllerProvider = Provider<FeedRefreshController>(
  (ref) => FeedRefreshController(
    ref.watch(podcastRepositoryProvider),
    onRefreshed: () async {
      // A foreground refresh is a sync trigger (S18); it never waits for it.
      ref.read(syncControllerProvider).requestSync();
      await ref.read(autoDownloaderProvider).run();
    },
  ),
);

/// The problem of the last refresh of one podcast, null when it succeeded.
final refreshProblemProvider = StreamProvider.family<RefreshProblem?, Uri>(
  (ref, feedUrl) =>
      ref.watch(podcastRepositoryProvider).watchRefreshProblem(feedUrl),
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
    isDownloaded: (feedUrl, guid) async {
      final download = await ref
          .read(downloadManagerProvider)
          .get(feedUrl, guid);
      return download?.status == DownloadStatus.downloaded;
    },
  );
});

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

/// System share sheet for OPML export (S5). Tests override it with a fake.
final fileSharerProvider = Provider<FileSharer>(
  (ref) => const SharePlusFileSharer(),
);

final subscriptionsProvider = StreamProvider<List<Podcast>>(
  (ref) => ref.watch(podcastRepositoryProvider).watchSubscriptions(),
);

/// Foreground audio player, disposed with the container.
final Provider<EpisodePlayer> episodePlayerProvider = Provider<EpisodePlayer>((
  ref,
) {
  final player = JustAudioEpisodePlayer(
    states: ref.watch(episodeStateRepositoryProvider),
    localFiles: ref.watch(downloadManagerProvider),
    podcastSettings: ref.watch(podcastPlaybackSettingsRepositoryProvider),
    chapters: ref.watch(episodeChaptersProvider),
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

/// The "Continue listening" row of the library: empty until both the started
/// episodes and the subscriptions have loaded.
final continueListeningProvider = Provider<List<ContinueItem>>((ref) {
  final started = ref.watch(startedEpisodesProvider).value;
  final podcasts = ref.watch(subscriptionsProvider).value;
  if (started == null || podcasts == null) return const [];
  return continueListening(started, podcasts);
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

/// What an evaluation needs: the subscribed podcasts' episodes, their states
/// and the downloads. Loading until every source has emitted once.
typedef _SmartListInputs = ({
  List<SmartListEpisode> episodes,
  Map<EpisodeRef, EpisodeState> states,
  List<EpisodeDownload> downloads,
});

final _smartListInputsProvider = Provider<AsyncValue<_SmartListInputs>>((ref) {
  final podcasts = ref.watch(subscriptionsProvider);
  final states = ref.watch(allEpisodeStatesProvider);
  final downloads = ref.watch(downloadsProvider);
  for (final source in [podcasts, states, downloads]) {
    if (source.hasError && !source.hasValue) {
      return AsyncError(source.error!, source.stackTrace!);
    }
  }
  final p = podcasts.value;
  final s = states.value;
  final d = downloads.value;
  if (p == null || s == null || d == null) return const AsyncLoading();
  return AsyncData((
    episodes: [
      for (final podcast in p)
        for (final episode in podcast.episodes)
          SmartListEpisode(podcast, episode),
    ],
    states: s,
    downloads: d,
  ));
});

List<SmartListEpisode> _evaluate(
  SmartList list,
  _SmartListInputs inputs,
  DateTime now,
) => evaluateSmartList(
  list.definition,
  episodes: inputs.episodes,
  states: inputs.states,
  archived: {
    for (final e in inputs.states.entries)
      if (e.value.archived) e.key,
  },
  downloads: inputs.downloads,
  now: now,
);

/// The episodes of one list in order, live: re-evaluated when the list, the
/// podcasts' episodes, any episode state or archive flag, or a download
/// changes. An unknown or deleted id has none. Loading until the sources have
/// emitted.
final smartListEpisodesProvider =
    Provider.family<AsyncValue<List<SmartListEpisode>>, String>((ref, id) {
      final lists = ref.watch(smartListsProvider);
      final inputs = ref.watch(_smartListInputsProvider);
      final now = ref.watch(smartListClockProvider)();
      if (lists.hasError && !lists.hasValue) {
        return AsyncError(lists.error!, lists.stackTrace!);
      }
      final all = lists.value;
      if (all == null) return const AsyncLoading();
      final list = all.where((l) => l.id == id).firstOrNull;
      if (list == null) return const AsyncData([]);
      return inputs.whenData((i) => _evaluate(list, i, now));
    });

/// How many episodes each list has now, by list id.
final smartListCountsProvider = Provider<AsyncValue<Map<String, int>>>((ref) {
  final lists = ref.watch(smartListsProvider);
  final inputs = ref.watch(_smartListInputsProvider);
  final now = ref.watch(smartListClockProvider)();
  if (lists.hasError && !lists.hasValue) {
    return AsyncError(lists.error!, lists.stackTrace!);
  }
  final all = lists.value;
  if (all == null) return const AsyncLoading();
  if (all.isEmpty) return const AsyncData({});
  return inputs.whenData(
    (i) => {for (final l in all) l.id: _evaluate(l, i, now).length},
  );
});
