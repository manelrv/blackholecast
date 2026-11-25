import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:workmanager/workmanager.dart';

import '../../app/app_info.dart';
import '../../app/background_refresh.dart';
import '../../domain/episode_state_repository.dart' show EpisodeRef;
import '../credentials/secure_credential_store.dart';
import '../database/app_database.dart';
import '../database/device_database.dart';
import '../database/drift_playback_settings_repository.dart';
import '../database/drift_podcast_repository.dart';
import '../database/smart_list_automation_data.dart';
import '../feed/feed_fetcher.dart';
import 'local_notifications_notifier.dart';

/// Entry point of the background isolate, registered with `workmanager`.
///
/// Runs in its own isolate with its own plugin registrations (on iOS only
/// the keychain and notification plugins, see AppDelegate.swift). Nothing
/// here starts a download; smart lists are only read, for the notification.
@pragma('vm:entry-point')
void backgroundRefreshDispatcher() {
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
    client = (createClient ?? http.Client.new)();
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
      archivedRefs: () => archivedRefsFromDatabase(database),
    );

/// The archived episodes as stored now, whether archived here or applied from
/// another device by an earlier sync.
Future<Set<EpisodeRef>> archivedRefsFromDatabase(AppDatabase database) async =>
    {
      for (final a in await (database.select(
        database.episodeArchive,
      )..where((a) => a.archived.equals(true))).get())
        EpisodeRef(Uri.parse(a.feedUrl), a.guid),
    };
