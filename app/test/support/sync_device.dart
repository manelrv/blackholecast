import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_bookmark_repository.dart';
import 'package:blackholecast/data/database/drift_folder_repository.dart';
import 'package:blackholecast/data/database/drift_radio_favourites_repository.dart';
import 'package:blackholecast/data/database/drift_generated_transcripts.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/data/database/drift_history_repository.dart';
import 'package:blackholecast/data/database/drift_listening_stats_repository.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/database/drift_smart_list_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_credential_store.dart';
import 'fake_download_manager.dart';
import 'fake_sync_server.dart';

final syncEpoch = DateTime.utc(2026, 5, 1, 8);

/// One installation: its own database, repositories and [SyncEngine] against
/// a shared [FakeSyncServer]. [now] is the device clock (shared by the
/// repositories and the engine).
class SyncDevice {
  SyncDevice(
    this.server, {
    this.userId = 'u1',
    DateTime? start,
    this.transport,
    Map<String, List<String>>? feeds,
    QueryExecutor? executor,
    String? platform,
  }) : now = start ?? syncEpoch,
       feeds = feeds ?? {} {
    db = AppDatabase(executor ?? NativeDatabase.memory());
    addTearDown(db.close);
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async {
          final guids =
              this.feeds[request.url.toString()] ?? const ['g1', 'g2'];
          return http.Response(
            '<?xml version="1.0"?><rss version="2.0"><channel>'
            '<title>${request.url.host}</title>'
            '${[for (final g in guids) '<item><title>$g</title><guid>$g</guid>'
                  '<enclosure url="https://cdn.example.com/$g.mp3" '
                  'type="audio/mpeg"/></item>'].join()}</channel></rss>',
            200,
            headers: {'content-type': 'application/rss+xml; charset=utf-8'},
          );
        }),
        userAgent: 'test',
      ),
      clock: () => now,
      downloads: downloads,
      credentialStore: credentialStore,
    );
    states = DriftEpisodeStateRepository(db, clock: () => now);
    queue = DriftQueueRepository(db, clock: () => now);
    settings = DriftPlaybackSettingsRepository(db, clock: () => now);
    podcastSettings = DriftPodcastPlaybackSettingsRepository(
      db,
      clock: () => now,
    );
    history = DriftHistoryRepository(db, clock: () => now);
    stats = DriftListeningStatsRepository(db, clock: () => now);
    smartLists = DriftSmartListRepository(db, clock: () => now);
    bookmarks = DriftBookmarkRepository(db, clock: () => now);
    folders = DriftFolderRepository(db, clock: () => now);
    radio = DriftRadioFavouritesRepository(db, clock: () => now);
    lastStation = SettingsLastStationStore(db, clock: () => now);
    transcripts = DriftGeneratedTranscripts(
      db,
      clock: () => now,
      platform: platform,
    );
    engine = engineWith();
  }

  /// An engine over this device's database. By default it uses this device's
  /// session (the [generation] and a lock that serializes commits with it);
  /// [credentials] and [commit] replace them (a real `AuthSession`).
  SyncEngine engineWith({
    Future<SyncCredentials> Function()? credentials,
    Future<T> Function<T>(int generation, Future<T> Function() body)? commit,
    Future<void> Function(Uri feedUrl, int revision)? onRemoteUnsubscribed,
    Future<void> Function()? afterCommit,
    TranscriptTransport? transcriptTransport,
  }) => SyncEngine(
    db: db,
    transport: transport ?? server,
    credentials:
        credentials ??
        () async => (
          accessToken: FakeSyncServer.tokenFor(userId),
          userId: userId,
          generation: generation,
        ),
    commit: commit ?? _commit,
    clock: () => now,
    refreshFeed: (url) async {
      refreshed.add(url);
      await podcasts.refresh(url);
    },
    onRemoteUnsubscribed:
        onRemoteUnsubscribed ?? podcasts.cleanUpRemoteUnsubscribe,
    transcripts: transcriptTransport ?? server,
    generatedFiles: files,
    afterCommit: afterCommit,
  );

  Future<void> _tail = Future.value();

  /// The device's stand-in for `AuthSession.commit`: one commit at a time,
  /// refused when the session generation changed.
  Future<T> _commit<T>(int expected, Future<T> Function() body) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous.then((_) async {
      try {
        if (expected != generation) {
          throw const AccountException(AccountFailureKind.notSignedIn);
        }
        return await body();
      } finally {
        done.complete();
      }
    });
  }

  final FakeSyncServer server;
  final SyncTransport? transport;

  /// The transcript files of this device (what the transcript store holds).
  final files = FakeTranscriptFiles();
  String userId;

  final downloads = FakeDownloadManager();
  final credentialStore = FakeCredentialStore();

  /// The session generation (`AuthSession.generation`): a sign-in, sign-out
  /// or account switch bumps it; a run started under another one writes
  /// nothing.
  int generation = 1;
  DateTime now;
  final Map<String, List<String>> feeds;
  late final AppDatabase db;
  late final DriftPodcastRepository podcasts;
  late final DriftEpisodeStateRepository states;
  late final DriftQueueRepository queue;
  late final DriftPlaybackSettingsRepository settings;
  late final DriftPodcastPlaybackSettingsRepository podcastSettings;
  late final DriftHistoryRepository history;
  late final DriftListeningStatsRepository stats;
  late final DriftSmartListRepository smartLists;
  late final DriftBookmarkRepository bookmarks;
  late final DriftFolderRepository folders;
  late final DriftRadioFavouritesRepository radio;
  late final SettingsLastStationStore lastStation;
  late final DriftGeneratedTranscripts transcripts;
  late final SyncEngine engine;

  /// Feeds the engine asked to refresh, and those it asked to clean up.
  final refreshed = <Uri>[];

  /// The podcasts whose downloads were deleted (a remote tombstone's cleanup
  /// or a local unsubscribe).
  List<Uri> get unsubscribed => downloads.deletePodcastCalls;

  /// A run, then the background fetches of new subscriptions it started.
  Future<void> sync() async {
    await engine.run();
    await engine.refreshesDone;
    await engine.downloadsDone;
  }

  /// Generates a transcript here the way the app does: the file, then the
  /// sync metadata.
  Future<void> generate(
    Uri feedUrl,
    String guid,
    String vtt, {
    String language = 'es',
    String model = 'standard',
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(vtt));
    await files.write(feedUrl, guid, bytes, language: language, model: model);
    await transcripts.recordSaved(
      feedUrl,
      guid,
      bytes,
      language: language,
      model: model,
    );
  }

  /// Deletes it here the way the app does.
  Future<void> deleteGenerated(Uri feedUrl, String guid) async {
    await files.delete(feedUrl, guid);
    await transcripts.recordDeleted(feedUrl, guid);
  }

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<String?> setting(String key) async => (await (db.select(
    db.settings,
  )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;
}

int ms(DateTime t) => t.millisecondsSinceEpoch;

/// The generated transcript files of a device, in memory.
class FakeTranscriptFiles implements GeneratedTranscriptFiles {
  final kept = <String, Uint8List>{};

  /// What [write] refuses (a full disk).
  bool failWrites = false;

  /// Awaited at the start of [write] and [writeDownloaded] when set: a test
  /// pauses a download right before it touches the file.
  Future<void> Function()? beforeWrite;

  static String _key(Uri feedUrl, String guid) =>
      generatedTranscriptId(feedUrl, guid);

  @override
  Future<Uint8List?> read(Uri feedUrl, String guid) async =>
      kept[_key(feedUrl, guid)];

  @override
  Future<bool> write(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  }) async {
    await beforeWrite?.call();
    if (failWrites) return false;
    kept[_key(feedUrl, guid)] = vtt;
    return true;
  }

  @override
  Future<bool> writeDownloaded(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    required Future<bool> Function() stillExpected,
    String? language,
    String? model,
  }) async {
    await beforeWrite?.call();
    if (!await stillExpected()) return false;
    if (failWrites) return false;
    kept[_key(feedUrl, guid)] = vtt;
    return true;
  }

  @override
  Future<void> delete(Uri feedUrl, String guid) async {
    kept.remove(_key(feedUrl, guid));
  }

  String? text(Uri feedUrl, String guid) {
    final bytes = kept[_key(feedUrl, guid)];
    return bytes == null ? null : utf8.decode(bytes);
  }
}
