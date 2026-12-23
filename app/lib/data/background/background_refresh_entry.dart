import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:workmanager/workmanager.dart';

import '../../app/app_info.dart';
import '../../app/background_refresh.dart';
import '../../app/error_hooks.dart';
import '../../domain/episode_state_repository.dart' show EpisodeRef;
import '../../domain/feed_refresh.dart' show NewEpisode;
import '../credentials/secure_credential_store.dart';
import '../database/app_database.dart';
import '../database/device_database.dart';
import '../database/drift_playback_settings_repository.dart';
import '../database/drift_podcast_repository.dart';
import '../database/smart_list_automation_data.dart';
import '../feed/feed_fetcher.dart';
import '../network/platform_http_client.dart';
import 'local_notifications_notifier.dart';

/// Entry point of the background isolate, registered with `workmanager`.
///
/// Runs in its own isolate with its own plugin registrations (on iOS only
/// the keychain and notification plugins, see AppDelegate.swift). Nothing
/// here starts a download; smart lists are only read, for the notification.
@pragma('vm:entry-point')
void backgroundRefreshDispatcher() {
  // Uncaught errors reach the device log only: this isolate never writes the
  // recent errors file (the main isolate owns it).
  installErrorHooks();
  Workmanager().executeTask((task, inputData) => executeBackgroundRefresh());
}

/// One background run, from setup to cleanup, that never throws: opens the
/// database (shared with the UI isolate) and an HTTP client, runs
/// [runBackgroundRefresh] and closes both, each on its own so one failing
/// close cannot leak the other. True only when setup, the run and the
/// cleanup all worked.
///
/// [openDatabase], [createClient] and [run] replace the platform pieces in
/// tests.
Future<bool> executeBackgroundRefresh({
  AppDatabase Function()? openDatabase,
  http.Client Function()? createClient,
  Future<bool> Function(AppDatabase database, http.Client client)? run,
}) async {
  AppDatabase? database;
  http.Client? client;
  var ok = false;
  try {
    database = (openDatabase ?? openDeviceDatabase)();
    client = (createClient ?? createPlatformHttpClient)();
    ok = await (run ?? _run)(database, client);
  } catch (e) {
    debugPrint('Background refresh setup failed (${e.runtimeType}).');
  }
  try {
    client?.close();
  } catch (e) {
    ok = false;
    debugPrint('Closing the HTTP client failed (${e.runtimeType}).');
  }
  try {
    await database?.close();
  } catch (e) {
    ok = false;
    debugPrint('Closing the database failed (${e.runtimeType}).');
  }
  return ok;
}

Future<bool> _run(AppDatabase database, http.Client client) =>
    runBackgroundRefresh(
      repository: DriftPodcastRepository(
        database,
        FeedFetcher(client: client, userAgent: userAgent),
        credentialStore: const SecureCredentialStore(),
      ),
      settings: DriftPlaybackSettingsRepository(database),
      notifier: LocalNotificationsNotifier(),
      now: DateTime.now,
      locale: () => PlatformDispatcher.instance.locale,
      // Lists are read from the shared database here, in the worker; the
      // worker never syncs and never downloads (those wait for the app).
      smartListCounts: (recent) =>
          smartListNewCountsFromDatabase(database, recent, DateTime.now()),
      archivedRefs: (recent) => archivedRefsFromDatabase(database, recent),
    );

/// Which of the [recent] episodes are archived as stored now, whether
/// archived here or applied from another device by an earlier sync.
///
/// Bounded: only archived rows whose guid is one of the recent guids are read
/// (the feed URL is then matched by the caller). A stored feed URL that does
/// not parse is skipped, it does not fail the whole set.
Future<Set<EpisodeRef>> archivedRefsFromDatabase(
  AppDatabase database,
  List<NewEpisode> recent,
) async {
  final guids = {for (final r in recent) r.episode.guid};
  if (guids.isEmpty) return {};
  final rows =
      await (database.select(database.episodeArchive)
            ..where((a) => a.archived.equals(true))
            ..where((a) => a.guid.isIn(guids)))
          .get();
  return {
    for (final a in rows)
      if (Uri.tryParse(a.feedUrl) case final url?) EpisodeRef(url, a.guid),
  };
}
