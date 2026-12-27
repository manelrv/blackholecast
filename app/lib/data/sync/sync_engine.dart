import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../domain/account_repository.dart';
import '../../domain/plain_text.dart' show decodeHtmlEntities;
import '../../domain/playback_settings.dart';
import '../../domain/bookmark.dart';
import '../../domain/episode_list.dart' show parseEpisodeSort;
import '../../domain/folder.dart';
import '../../domain/generated_transcript_sync.dart';
import '../../domain/guid_credentials.dart';
import '../../domain/listening_stats.dart' show parseStatsDay;
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/radio_favourites.dart';
import '../../domain/smart_list.dart';
import '../../domain/sync.dart';
import '../../domain/transcript.dart' show transcriptMaxBytes;
import '../api/generated/exports.dart';
import '../database/app_database.dart';
import '../database/drift_generated_transcripts.dart' show TranscriptQuotaState;
import '../database/drift_folder_repository.dart' show DriftFolderRepository;
import '../database/drift_radio_favourites_repository.dart'
    show DriftRadioFavouritesRepository;
import '../database/drift_smart_list_repository.dart'
    show DriftSmartListRepository;
import '../database/episode_search_index.dart';
import '../database/sync_keys.dart';
import '../radio/last_station_store.dart'
    show decodeStoredLastStation, lastStationToJson, storedLastStation;
import 'queue_projection.dart';
import 'sync_transport.dart';

/// The access token for a request and the user it belongs to.
/// [generation] is the session generation they were issued under
/// (`AuthSession.generation`).
typedef SyncCredentials = ({String accessToken, String userId, int generation});

/// One sync run at a time between the device database and the server (S18,
/// S19; design in `docs/architecture.md`, "Account and sync").
///
/// A run needs a signed-in session. It pushes the items in `sync_outbox`
/// (built from their current rows), then keeps calling with the cursor until
/// the server says `more` is false, applying every page with the same
/// last-writer-wins rule as the server, `(updated_at, device_id)`. The sent
/// outbox rows are removed only after the last page of their request, and
/// only those that were not queued again meanwhile. Applying a remote change
/// never queues anything.
///
/// Every write of a run (applying a page, the cursor, clearing the outbox, the
/// clock measurement, binding the account) is one commit through the session
/// (`AuthSession.commit`): it takes the session lock, so no sign-in, sign-out
/// or refusal can happen in the middle of it, re-checks that the session
/// generation is still the one the run started under (else nothing is written
/// and the run fails with `notSignedIn`), commits, and releases the lock. The
/// lock is never held across the network.
///
/// For the items this device sent in a run, the server's answer is
/// authoritative: it may have clamped a stamp (a device clock far ahead), so
/// the stored stamp and value are adopted locally, unless the item was
/// changed again after it was sent. Local stamps never repeat (see
/// `AppDatabase.allocateStamp`), so two edits in one millisecond both reach
/// the server.
///
/// Nothing from an item (feed URL, GUID, title, value) or a token is logged
/// or put in an exception.
class SyncEngine implements SyncRunner {
  SyncEngine({
    required this._db,
    required this._transport,
    required this._credentials,
    required this._commit,
    DateTime Function()? clock,
    this._refreshFeed,
    this._onRemoteUnsubscribed,
    this._transcripts,
    this._generatedFiles,
    this.maxItemsPerRequest = 500,
    @visibleForTesting this.afterCommit,
  }) : _clock = clock ?? DateTime.now;

  /// An engine that never talks to a server: it only merges items that came
  /// from somewhere else (the data export import, [mergeImported]) with the
  /// rules of a pulled page, on the same database.
  SyncEngine.merging({
    required AppDatabase db,
    DateTime Function()? clock,
    Future<void> Function(Uri feedUrl)? refreshFeed,
    Future<void> Function(Uri feedUrl, int revision)? onRemoteUnsubscribed,
    GeneratedTranscriptFiles? generatedFiles,
  }) : this(
         db: db,
         transport: const _NoTransport(),
         credentials: () async =>
             throw const SyncException(SyncFailureKind.notSignedIn),
         commit: <T>(int generation, Future<T> Function() body) => body(),
         clock: clock,
         refreshFeed: refreshFeed,
         onRemoteUnsubscribed: onRemoteUnsubscribed,
         generatedFiles: generatedFiles,
       );

  /// Items per request (the server accepts 1000 and 1 MiB).
  final int maxItemsPerRequest;
  static const _maxRequestBytes = 700 * 1024;
  static const _clockSamples = 5;
  static const _concurrentFetches = 3;

  final AppDatabase _db;
  final SyncTransport _transport;
  final Future<SyncCredentials> Function() _credentials;
  final DateTime Function() _clock;
  final Future<T> Function<T>(int generation, Future<T> Function() body)
  _commit;

  /// Called after a page was committed, before its clean-up (tests).
  final Future<void> Function()? afterCommit;

  /// The session generation of the run in progress.
  int _runGeneration = 0;

  /// This installation's id, read before the run's first transaction: it is a
  /// cached future that may have to open a transaction of its own, so awaiting
  /// it inside one can wait for a transaction queued behind it.
  late String _deviceId;

  /// Fetches a subscription that arrived from another device (its row has a
  /// title and no episodes yet). Failures are dropped: the next refresh tries
  /// again.
  final Future<void> Function(Uri feedUrl)? _refreshFeed;

  /// Cleans up what the database cannot (downloaded files, the saved login)
  /// after a remote unsubscribe, given the revision the tombstone was written
  /// as: it runs under the podcast's own lock and does nothing when the
  /// podcast is not that tombstone any more (`cleanUpRemoteUnsubscribe`).
  final Future<void> Function(Uri feedUrl, int revision)? _onRemoteUnsubscribed;

  /// The blob routes and the transcript files (D35). Without either, generated
  /// transcripts do not sync: their outbox rows wait and nothing is pulled
  /// into files.
  final TranscriptTransport? _transcripts;
  final GeneratedTranscriptFiles? _generatedFiles;

  /// Why a transcript upload failed this run in a way that can pass; thrown
  /// once everything else has synced, so the controller retries with its
  /// backoff.
  SyncException? _transcriptFailure;

  /// This run sent the tombstone of a generated transcript: the server freed
  /// its blob, so a full quota may have room again.
  bool _sentTranscriptTombstone = false;

  Future<void> _downloads = Future.value();

  /// Completes when the transcript downloads started so far are done (never
  /// with an error). A run does not wait for them.
  Future<void> get downloadsDone => _downloads;

  Future<void>? _running;
  final _toFetch = <String>{};
  Future<void> _fetches = Future.value();

  /// Completes when the fetches of the subscriptions applied so far are done
  /// (never with an error). A run does not wait for them.
  Future<void> get refreshesDone => _fetches;

  @override
  Future<void> run() => _running ??= _guarded().whenComplete(() {
    _running = null;
  });

  Future<void> _guarded() async {
    try {
      await _run();
    } on SyncException {
      rethrow;
    } catch (_) {
      // A local database error: its text could hold item values.
      throw const SyncException(SyncFailureKind.unknown);
    } finally {
      _startFetches();
    }
  }

  Future<void> _run() async {
    final credentials = await _signedIn();
    _runGeneration = credentials.generation;
    _transcriptFailure = null;
    _sentTranscriptTombstone = false;
    _deviceId = await _db.deviceId();
    await _bindAccount(credentials.userId);
    var retriedCursor = false;
    while (true) {
      try {
        await _pass(credentials.accessToken);
        if (_sentTranscriptTombstone && await _db.transcriptQuotaFull()) {
          // Uploads waited for room: a deletion has just made some.
          _sentTranscriptTombstone = false;
          await _write(_db.clearTranscriptQuotaFull);
          await _pass(credentials.accessToken);
        }
        break;
      } on SyncException catch (e) {
        if (e.kind != SyncFailureKind.invalidCursor || retriedCursor) rethrow;
        retriedCursor = true;
        await _write(() => _delete(SyncKeys.cursor));
      }
    }
    await _write(() async {
      await _put(SyncKeys.lastSyncedAt, '${_clock().millisecondsSinceEpoch}');
      final waiting = await _db.select(_db.syncOutbox).get();
      if (waiting.isEmpty) await _rebaseStamps();
    });
    _startDownloads(credentials.accessToken);
    if (_transcriptFailure case final failure?) throw failure;
  }

  /// Stamps the server clamped (or a clock that was set back) must not keep
  /// every later stamp ahead: lower the allocator to the newest stamp that
  /// still sits on a row that can sync. A row that can never be sent is
  /// ignored, or it would pin the allocator for good. Call it in a commit.
  Future<void> _rebaseStamps() async {
    final last = await _db.lastStamp();
    final now = _clock().millisecondsSinceEpoch + await _db.clockOffsetMs();
    if (last <= now) return;
    var newest = 0;
    void see(DateTime at) {
      final ms = at.toUtc().millisecondsSinceEpoch;
      if (ms > newest) newest = ms;
    }

    final own = _deviceId;
    for (final p in await (_db.select(
      _db.podcasts,
    )..where((p) => p.deviceId.equals(own))).get()) {
      if (_validFeedUrl(p.feedUrl)) see(p.updatedAt);
    }
    for (final s in await (_db.select(
      _db.episodeStates,
    )..where((s) => s.deviceId.equals(own))).get()) {
      if (_validFeedUrl(s.feedUrl) && _validGuid(s.feedUrl, s.guid)) {
        see(s.updatedAt);
      }
    }
    final meta = await _db.select(_db.queueMeta).getSingleOrNull();
    if (meta != null && meta.deviceId == own) see(meta.updatedAt);
    for (final s in await (_db.select(
      _db.settingStamps,
    )..where((s) => s.deviceId.equals(own))).get()) {
      see(s.updatedAt);
    }
    for (final s in await (_db.select(
      _db.podcastPlaybackSettings,
    )..where((s) => s.deviceId.equals(own))).get()) {
      if (_podcastSettingsValid(s)) see(s.updatedAt);
    }
    for (final h in await (_db.select(
      _db.listeningHistory,
    )..where((h) => h.deviceId.equals(own))).get()) {
      if (_historyOf(h) != null) see(h.updatedAt);
    }
    for (final r in await (_db.select(
      _db.listeningStats,
    )..where((r) => r.deviceId.equals(own))).get()) {
      if (_statOf(r) != null) see(r.updatedAt);
    }
    for (final a in await (_db.select(
      _db.episodeArchive,
    )..where((a) => a.deviceId.equals(own))).get()) {
      if (_archiveOf(a) != null) see(a.updatedAt);
    }
    for (final l in await (_db.select(
      _db.smartLists,
    )..where((l) => l.deviceId.equals(own))).get()) {
      if (_smartListOf(l) != null) see(l.updatedAt);
    }
    for (final k in await (_db.select(
      _db.bookmarks,
    )..where((k) => k.deviceId.equals(own))).get()) {
      if (_bookmarkOf(k) != null) see(k.updatedAt);
    }
    for (final f in await (_db.select(
      _db.folders,
    )..where((f) => f.deviceId.equals(own))).get()) {
      if (_folderOf(f) != null) see(f.updatedAt);
    }
    for (final m in await (_db.select(
      _db.podcastFolders,
    )..where((m) => m.deviceId.equals(own))).get()) {
      if (_podcastFolderOf(m) != null) see(m.updatedAt);
    }
    for (final e in await (_db.select(
      _db.podcastEpisodeSorts,
    )..where((e) => e.deviceId.equals(own))).get()) {
      if (_episodeSortOf(e) != null) see(e.updatedAt);
    }
    for (final f in await (_db.select(
      _db.radioFavourites,
    )..where((f) => f.deviceId.equals(own))).get()) {
      if (_radioFavouriteOf(f) != null) see(f.updatedAt);
    }
    for (final t in await (_db.select(
      _db.generatedTranscripts,
    )..where((t) => t.deviceId.equals(own))).get()) {
      if (_generatedTranscriptOf(t) != null) see(t.updatedAt);
    }
    if (newest < last) await _db.setLastStamp(newest);
  }

  /// One commit of the run (see the class comment). Never nest them: the
  /// session lock is not reentrant.
  Future<T> _write<T>(Future<T> Function() body) async {
    try {
      return await _commit<T>(_runGeneration, () => _db.transaction(body));
    } on AccountException {
      // The session changed since the run started.
      throw const SyncException(SyncFailureKind.notSignedIn);
    }
  }

  Future<SyncCredentials> _signedIn() async {
    try {
      return await _credentials();
    } on AccountException catch (e) {
      throw SyncException(switch (e.kind) {
        AccountFailureKind.notSignedIn => SyncFailureKind.notSignedIn,
        AccountFailureKind.sessionChanged => SyncFailureKind.sessionChanged,
        AccountFailureKind.network => SyncFailureKind.network,
        AccountFailureKind.accountsUnavailable => SyncFailureKind.unavailable,
        _ => SyncFailureKind.unknown,
      });
    }
  }

  /// [local] in the clock local changes are stamped with (the database's).
  Future<int> stampClockMs(DateTime local) => _db.stampClockMs(local);

  /// The stamp bound recorded under [key] by an earlier import, if any.
  Future<int?> recordedClampBound(String key) async =>
      int.tryParse(await _get(key) ?? '');

  /// Merges [changes], items read from a data export (T2 of
  /// `odd/tasks/data-export.md`), with exactly the rule of a pulled page: per
  /// item the greater `(updated_at, device_id)` wins, a newer tombstone
  /// removes, nothing the items do not carry is deleted. All the rows and the
  /// outbox entries of the winners are one transaction, so a failure leaves
  /// the database as it was. The winners keep their stamps and are queued for
  /// the next sync (counters of another device are the one exception: only
  /// this device's counters are ever sent, see `_statsItemOf`). After the
  /// commit the text of each transcript that won is saved through
  /// [transcriptBytes] (null: not available), like a downloaded one, and the
  /// follow-ups of a pulled page run (fetching new subscriptions, removing
  /// the downloads of unsubscribed ones).
  Future<ImportMergeResult> mergeImported(
    SyncChanges changes, {
    Future<Uint8List?> Function(String transcriptId)? transcriptBytes,
    (String key, int bound)? clampLedger,
  }) async {
    // Never created here: a merge that fails must leave the database as it
    // was, and nothing in it needs the id (an installation without one has
    // no counters of its own to tell from the others').
    final own = await _db.existingDeviceId() ?? '';
    final effects = _Effects();
    final counts = <String, MergeCounts>{};
    final queued = <(String, String)>[];
    final wonTranscripts = <String>[];
    var foreignStats = false;
    await _write(() async {
      await _applyChanges(
        changes,
        effects,
        (_, _, _) => false,
        queueKeys: const {},
        replay: false,
        record: (kind, itemKey, outcome) {
          counts.putIfAbsent(kind, MergeCounts.new).count(outcome);
          if (outcome == MergeOutcome.skipped) return;
          if (kind == SyncKind.listeningStats &&
              parseStatsKey(itemKey)?.$3 != own) {
            foreignStats = true;
            return;
          }
          queued.add((kind, itemKey));
          if (kind == SyncKind.generatedTranscript) wonTranscripts.add(itemKey);
        },
      );
      // Part of the same transaction: recorded only for a merge that commits.
      if (clampLedger case (final key, final bound)) await _put(key, '$bound');
      if (queued.isEmpty) return;
      final first = await _db.allocateOutboxGenerations(queued.length);
      await _db.batch((batch) {
        batch.insertAll(_db.syncOutbox, [
          for (final (i, (kind, itemKey)) in queued.indexed)
            SyncOutboxCompanion.insert(
              kind: kind,
              itemKey: itemKey,
              enqueuedAt: first + i,
            ),
        ], mode: InsertMode.insertOrReplace);
      });
    });
    _toFetch.addAll(effects.fetch);
    var failed = 0;
    final bytesOf = transcriptBytes;
    if (wonTranscripts.isNotEmpty && _generatedFiles != null) {
      for (final id in wonTranscripts) {
        try {
          final row = await _transcriptRow(id);
          if (row == null || row.removed || row.downloaded) continue;
          final vtt = bytesOf == null ? null : await bytesOf(id);
          if (vtt == null ||
              transcriptSha256(vtt) != row.sha256 ||
              !await _keepBytes(row, vtt)) {
            failed++;
          }
        } catch (_) {
          // The rows are committed; this text is counted as not saved.
          failed++;
        }
      }
    }
    try {
      await _afterApplied(effects);
    } finally {
      _startFetches();
    }
    return ImportMergeResult(
      counts,
      transcriptFilesFailed: failed,
      foreignStats: foreignStats,
    );
  }

  @override
  Future<void> reset() => _db.transaction(() async {
    for (final name in [
      SyncKeys.cursor,
      SyncKeys.accountId,
      SyncKeys.lastSyncedAt,
    ]) {
      await _delete(name);
    }
    await _db.delete(_db.syncOutbox).go();
    await _db.delete(_db.syncQueueRetained).go();
    await _db.clearTranscriptQuotaFull();
  });

  @override
  Future<DateTime?> lastSyncedAt() async {
    final ms = int.tryParse(await _get(SyncKeys.lastSyncedAt) ?? '');
    return ms == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// Fires when the newest `enqueued_at` rises: a local change was queued (or
  /// was there when listening started). Removing sent rows never fires, and
  /// remote applies queue nothing.
  @override
  Stream<void> get pendingChanges {
    int? last;
    return _db
        .customSelect(
          'SELECT MAX(enqueued_at) AS m FROM sync_outbox',
          readsFrom: {_db.syncOutbox},
        )
        .watch()
        .map((rows) => rows.single.read<int?>('m'))
        .where((newest) {
          final before = last;
          last = newest;
          return newest != null && (before == null || newest > before);
        })
        .map((_) {});
  }

  // --- stored sync state ----------------------------------------------------

  Future<String?> _get(String name) async => (await (_db.select(
    _db.settings,
  )..where((s) => s.key.equals(name))).getSingleOrNull())?.value;

  Future<void> _put(String name, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion(key: Value(name), value: Value(value)),
      );

  Future<void> _delete(String name) =>
      (_db.delete(_db.settings)..where((s) => s.key.equals(name))).go();

  // --- the account ------------------------------------------------------------

  /// A cursor belongs to the account that received it. When the signed-in
  /// user is not the one it was issued for (or none was recorded), start from
  /// the beginning and queue every synced item, so the first sync of an
  /// account merges both ways.
  Future<void> _bindAccount(String userId) async {
    if (await _get(SyncKeys.accountId) == userId) return;
    await _write(() async {
      await _delete(SyncKeys.cursor);
      // The quota belongs to the account that was refused.
      await _db.clearTranscriptQuotaFull();
      await _enqueueSnapshot();
      await _put(SyncKeys.accountId, userId);
    });
  }

  Future<void> _enqueueSnapshot() async {
    final items = <(String, String)>[
      for (final p in await _db.select(_db.podcasts).get())
        (SyncKind.subscription, p.feedUrl),
      for (final s in await _db.select(_db.episodeStates).get())
        (SyncKind.episodeState, episodeStateKey(s.feedUrl, s.guid)),
      if (await _db.select(_db.queueMeta).getSingleOrNull() != null)
        (SyncKind.queue, ''),
      for (final s in await (_db.select(
        _db.settings,
      )..where((r) => r.key.isIn(SyncedSettings.syncedKeys))).get())
        (SyncKind.setting, s.key),
      for (final s in await _db.select(_db.podcastPlaybackSettings).get())
        (SyncKind.podcastSettings, s.feedUrl),
      for (final h in await _db.select(_db.listeningHistory).get())
        (SyncKind.history, episodeStateKey(h.feedUrl, h.guid)),
      for (final a in await _db.select(_db.episodeArchive).get())
        (SyncKind.episodeArchive, episodeStateKey(a.feedUrl, a.guid)),
      for (final l in await _db.select(_db.smartLists).get())
        (SyncKind.smartList, l.id),
      for (final k in await _db.select(_db.bookmarks).get())
        if (!isLocalFeedUrl(k.feedUrl)) (SyncKind.bookmark, k.id),
      for (final f in await _db.select(_db.folders).get())
        (SyncKind.folder, f.id),
      for (final m in await _db.select(_db.podcastFolders).get())
        (SyncKind.podcastFolder, m.feedUrl),
      for (final e in await _db.select(_db.podcastEpisodeSorts).get())
        (SyncKind.episodeSort, e.feedUrl),
      for (final f in await _db.select(_db.radioFavourites).get())
        (SyncKind.radioFavourite, f.stationId),
      // A live transcript this device does not hold has no blob to go with it.
      for (final t in await _db.select(_db.generatedTranscripts).get())
        if (t.removed || t.downloaded) (SyncKind.generatedTranscript, t.id),
      // Only this device's counters: the others' rows belong to their device.
      for (final r in await (_db.select(
        _db.listeningStats,
      )..where((r) => r.deviceId.equals(_deviceId))).get())
        (SyncKind.listeningStats, statsKey(r.day, r.feedUrl, r.deviceId)),
    ].where((i) => !isLocalOnlySyncItem(i.$1, i.$2)).toList();
    if (items.isEmpty) return;
    final first = await _db.allocateOutboxGenerations(items.length);
    await _db.batch((batch) {
      batch.insertAll(_db.syncOutbox, [
        for (final (i, (kind, itemKey)) in items.indexed)
          SyncOutboxCompanion.insert(
            kind: kind,
            itemKey: itemKey,
            enqueuedAt: first + i,
          ),
      ], mode: InsertMode.insertOrReplace);
    });
  }

  // --- one pass ---------------------------------------------------------------

  Future<void> _pass(String accessToken) async {
    // The first run of a build with history pulls everything once: an older
    // build may have moved the account cursor past history items it could
    // not store (L10). Merging is idempotent. The flag is stored with the
    // first applied page (see _applyPage): from then on the stored cursor
    // continues that full pull, even after a failure between pages. The
    // pull is a replay (see _wins) until it reaches its last page: a marker
    // stored with each page but the last keeps the resumed passes in replay.
    final fullPull =
        await _get(SyncKeys.historyPulled) != SyncKeys.fullPullLevel;
    var replay = fullPull || await _get(SyncKeys.fullPullInProgress) != null;
    String? cursor = fullPull ? null : await _get(SyncKeys.cursor);
    _replayAbandoned = false;
    // One exchange, in replay or not as the stored state says now: a replay
    // that ended as not complete (see [_replayAbandoned]) is over for the rest
    // of this pass, whose later exchanges continue from the cursor as ordinary
    // pulls; the next run starts the replay again.
    Future<String?> exchange(_Chunk chunk) async {
      final next = await _exchange(accessToken, chunk, cursor, replay: replay);
      if (_replayAbandoned) {
        replay = false;
        _replayAbandoned = false;
      }
      return next;
    }

    if (await _hasBlobsToUpload()) {
      // Learn what the server holds first: there is one blob per transcript,
      // so a transcript that lost to a newer one (another device generated it
      // again) must not overwrite the winner's bytes. A loser's row is
      // replaced by the winner here, and so is not uploaded.
      cursor = await exchange(_Chunk());
    }
    final uploaded = await _uploadBlobs(accessToken);
    // Asked again in every run: a server that lost the capability (a
    // rollback) must not get the orders it would drop.
    _sortsAllowed = false;
    _sortsGated = 0;
    _radioAllowed = false;
    _radioGated = 0;
    _lastStationAllowed = false;
    _lastStationGated = 0;
    for (final chunk in await _plan(uploaded)) {
      cursor = await exchange(chunk);
      await _clearSentRows(chunk);
      if (chunk.generatedTranscripts.any((g) => g.removed)) {
        _sentTranscriptTombstone = true;
      }
    }
    // The first answer that lists the capability came during this run: what
    // waited for it (episode orders, the default order, favourite stations)
    // goes now.
    if ((_sortsAllowed && _sortsGated > 0) ||
        (_radioAllowed && _radioGated > 0) ||
        (_lastStationAllowed && _lastStationGated > 0)) {
      var chunks = await _plan(uploaded);
      var next = 0;
      while (next < chunks.length) {
        final chunk = chunks[next++];
        cursor = await exchange(chunk);
        await _clearSentRows(chunk);
        // An answer without a capability (a rollback during this run): the
        // chunks still to send were built with items that need it (favourite
        // stations, orders, the last station). Plan again so those wait, and
        // the other kinds still go in this run.
        if (chunks.skip(next).any(_holdsGatedItem)) {
          chunks = await _plan(uploaded);
          next = 0;
        }
      }
    }
  }

  /// Set by [_applyPage] when it lowered the stored level because the replay
  /// it belonged to is not complete (a page came from a server without the
  /// capability, or a rollback ended): the replay must start again from the
  /// beginning in the next run, and nothing later in this pass may complete it.
  bool _replayAbandoned = false;

  /// Whether the answer to the last request that carried items listed the
  /// `episode_sort` capability.
  bool _answeredCapable = false;

  /// Whether the answer to the last request that carried items listed the
  /// `radio_favourite` capability.
  bool _answeredRadio = false;

  /// Clears the rows of [chunk] from the outbox, except episode orders and the
  /// default order when the answer to their request did not list the
  /// capability (the server was rolled back since the one before): it ignored
  /// the orders and answered 200, so they are still to be sent.
  ///
  /// Favourite stations likewise wait when the answer lacked `radio_favourite`:
  /// a server rolled back to before them ignores the kind and answers 200.
  Future<void> _clearSentRows(_Chunk chunk) => _clearSent([
    for (final r in chunk.rows)
      if (r.kind == SyncKind.radioFavourite
          ? _answeredRadio
          : _answeredCapable ||
                !(r.kind == SyncKind.episodeSort ||
                    (r.kind == SyncKind.setting &&
                        r.itemKey == SyncedSettings.defaultEpisodeSort)))
        r,
  ]);

  /// Whether [chunk] carries an item whose capability the last answer lacked.
  bool _holdsGatedItem(_Chunk chunk) => chunk.rows.any(
    (r) =>
        (!_radioAllowed && r.kind == SyncKind.radioFavourite) ||
        (!_lastStationAllowed && _isLastStationRow(r.kind, r.itemKey)) ||
        (!_sortsAllowed &&
            (r.kind == SyncKind.episodeSort ||
                (r.kind == SyncKind.setting &&
                    r.itemKey == SyncedSettings.defaultEpisodeSort))),
  );

  static bool _isLastStationRow(String kind, String itemKey) =>
      kind == SyncKind.setting && itemKey == SyncedSettings.lastStation;

  /// Whether the last answer of this run listed the `episode_sort`
  /// capability. Episode orders and the default order are only sent from
  /// then on: a server from before it would drop the orders yet answer 200 (so
  /// they would count as sent) and answer 400 to the setting. Asked again in
  /// every run and kept nowhere; until an answer lists it those items wait in
  /// the outbox, the other kinds go as always.
  bool _sortsAllowed = false;

  /// How many queued orders (and default orders) the last plan held back.
  int _sortsGated = 0;

  /// Whether the last answer of this run listed the `radio_favourite`
  /// capability. Favourite stations are only sent from then on (a server
  /// from before them would drop them yet answer 200, so they would count as
  /// sent); until an answer lists it they wait in the outbox and the other
  /// kinds go as always.
  bool _radioAllowed = false;

  /// How many queued favourite stations the last plan held back.
  int _radioGated = 0;

  /// Whether the last answer of this run listed the `last_station`
  /// capability. The `last_station` setting is only sent from then on: a
  /// server from before it refuses the key, and with it the whole request;
  /// until an answer lists it the value waits in the outbox and the other
  /// kinds and settings go as always.
  bool _lastStationAllowed = false;

  /// How many queued `last_station` settings the last plan held back.
  int _lastStationGated = 0;

  /// Sends [changes] with [cursor], then pulls page after page until `more`
  /// is false; every page is applied and its cursor stored in one transaction.
  /// Returns the last cursor.
  ///
  /// [replay] marks the full pull that a sync level bump triggered: rows of
  /// the kinds that gained fields at that level are re-read with the same
  /// stamp, so they may fill the new fields (see [_wins]).
  Future<String?> _exchange(
    String accessToken,
    _Chunk chunk,
    String? cursor, {
    bool replay = false,
  }) async {
    var sending = chunk.changes;
    while (true) {
      final sentAt = _clock();
      final response = await _transport.sync(
        accessToken,
        SyncRequest(cursor: cursor, changes: sending),
      );
      final receivedAt = _clock();
      await _recordClock(response.serverTime, sentAt, receivedAt);
      final capable =
          response.capabilities?.contains(episodeSortCapability) ?? false;
      final radio =
          response.capabilities?.contains(radioFavouriteCapability) ?? false;
      final lastStation =
          response.capabilities?.contains(lastStationCapability) ?? false;
      await _applyPage(response, chunk, replay, capable, radio);
      _sortsAllowed = capable;
      _radioAllowed = radio;
      _lastStationAllowed = lastStation;
      if (sending != null) {
        _answeredCapable = capable;
        _answeredRadio = radio;
      }
      cursor = response.cursor;
      if (!response.more) return cursor;
      sending = null;
    }
  }

  // --- the clock ----------------------------------------------------------------

  /// Offset = server time minus the midpoint of the request on the device
  /// clock; the stored offset is the median of the last few measurements, so
  /// one slow request does not move it much.
  Future<void> _recordClock(
    int serverTime,
    DateTime sentAt,
    DateTime receivedAt,
  ) async {
    final midpoint =
        (sentAt.millisecondsSinceEpoch + receivedAt.millisecondsSinceEpoch) ~/
        2;
    await _write(() async {
      final samples = [
        for (final part in (await _get(SyncKeys.clockSamples) ?? '').split(','))
          ?int.tryParse(part),
        serverTime - midpoint,
      ];
      final recent = samples.sublist(max(0, samples.length - _clockSamples));
      final sorted = [...recent]..sort();
      final mid = sorted.length ~/ 2;
      final median = sorted.length.isOdd
          ? sorted[mid]
          : (sorted[mid - 1] + sorted[mid]) ~/ 2;
      await _put(SyncKeys.clockSamples, recent.join(','));
      await _put(SyncKeys.clockOffsetMs, '$median');
    });
  }

  // --- building the requests --------------------------------------------------

  /// [uploaded] maps the id of each transcript whose blob went up this run to
  /// the SHA-256 of the bytes that went up.
  Future<List<_Chunk>> _plan(Map<String, String> uploaded) => _write(() async {
    final rows = await (_db.select(
      _db.syncOutbox,
    )..orderBy([(o) => OrderingTerm.asc(o.enqueuedAt)])).get();
    final deviceId = _deviceId;
    await _pruneRetained();
    final built = <_Built>[];
    final dropped = <_Sent>[];
    final droppedKinds = <String, int>{};
    for (final row in rows) {
      // My files never leave the device (S4); nothing queues them, and a row
      // that got here anyway is dropped like any unsendable one.
      final item = isLocalOnlySyncItem(row.kind, row.itemKey)
          ? null
          : switch (row.kind) {
              SyncKind.subscription => await _subscriptionOf(row.itemKey),
              SyncKind.episodeState => await _episodeStateOf(row.itemKey),
              SyncKind.queue => await _queueOf(),
              SyncKind.setting => await _settingOf(row.itemKey, deviceId),
              SyncKind.podcastSettings => await _podcastSettingsOf(row.itemKey),
              SyncKind.history => await _historyItemOf(row.itemKey),
              SyncKind.listeningStats => await _statsItemOf(
                row.itemKey,
                deviceId,
              ),
              SyncKind.episodeArchive => await _archiveItemOf(row.itemKey),
              SyncKind.smartList => await _smartListItemOf(row.itemKey),
              SyncKind.bookmark => await _bookmarkItemOf(row.itemKey),
              SyncKind.folder => await _folderItemOf(row.itemKey),
              SyncKind.podcastFolder => await _podcastFolderItemOf(row.itemKey),
              SyncKind.episodeSort => await _episodeSortItemOf(row.itemKey),
              SyncKind.radioFavourite => await _radioFavouriteItemOf(
                row.itemKey,
              ),
              SyncKind.generatedTranscript => await _generatedTranscriptItemOf(
                row.itemKey,
              ),
              _ => null,
            };
      // Episode orders and the default order go only to a server that says it
      // knows them (see [_sortsAllowed]): they wait in the outbox.
      if (!_sortsAllowed &&
          (row.kind == SyncKind.episodeSort ||
              (row.kind == SyncKind.setting &&
                  row.itemKey == SyncedSettings.defaultEpisodeSort))) {
        _sortsGated++;
        continue;
      }
      // Favourite stations go only to a server that lists `radio_favourite`.
      if (!_radioAllowed && row.kind == SyncKind.radioFavourite) {
        _radioGated++;
        continue;
      }
      // The last station goes only to a server that lists `last_station`.
      if (!_lastStationAllowed && _isLastStationRow(row.kind, row.itemKey)) {
        _lastStationGated++;
        continue;
      }
      // A live transcript goes out only with the hash whose bytes this run
      // uploaded: it was regenerated since (or its blob is waiting), so the
      // row stays queued and the next run uploads the new bytes first.
      if (item is SyncGeneratedTranscript &&
          !item.removed &&
          uploaded[item.id] != item.sha256) {
        continue;
      }
      if (item == null) {
        // A missing row, or an item the server would refuse: it can never be
        // sent, and one such item would fail every request.
        dropped.add(_Sent(row));
        droppedKinds.update(row.kind, (n) => n + 1, ifAbsent: () => 1);
      } else {
        built.add(_Built(row, item));
      }
    }
    await _deleteRows(dropped);
    _reportDropped(droppedKinds);
    return _chunks(built);
  });

  /// How many outbox rows the last run's plan dropped, by kind (never values).
  Map<String, int> get lastDroppedCounts => Map.unmodifiable(_dropped);
  Map<String, int> _dropped = const {};

  /// Once per run: `sync: dropped 2 history, 1 smart_list` (kinds sorted by
  /// wire name; counts only: no URL, title or id).
  void _reportDropped(Map<String, int> counts) {
    _dropped = counts;
    if (counts.isEmpty) return;
    final kinds = counts.keys.toList()..sort();
    debugPrint(
      'sync: dropped ${[for (final k in kinds) '${counts[k]} $k'].join(', ')}',
    );
  }

  List<_Chunk> _chunks(List<_Built> built) {
    const order = [
      SyncKind.subscription,
      SyncKind.episodeState,
      SyncKind.queue,
      SyncKind.setting,
      SyncKind.podcastSettings,
      SyncKind.history,
      SyncKind.listeningStats,
      SyncKind.episodeArchive,
      SyncKind.smartList,
      SyncKind.bookmark,
      // The server applies folders before memberships.
      SyncKind.folder,
      SyncKind.podcastFolder,
      SyncKind.episodeSort,
      SyncKind.radioFavourite,
      SyncKind.generatedTranscript,
    ];
    final sorted = [
      for (final kind in order) ...built.where((b) => b.kind == kind),
    ];
    final chunks = <_Chunk>[];
    var current = _Chunk();
    for (final b in sorted) {
      if (b.bytes > _maxRequestBytes) continue; // would never fit
      if (current.count >= maxItemsPerRequest ||
          current.bytes + b.bytes > _maxRequestBytes) {
        chunks.add(current);
        current = _Chunk();
      }
      current.add(b);
    }
    if (current.count > 0 || chunks.isEmpty) chunks.add(current);
    return chunks;
  }

  Future<Object?> _subscriptionOf(String feedUrl) async {
    final row = await (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(feedUrl))).getSingleOrNull();
    if (row == null || !_validFeedUrl(row.feedUrl)) return null;
    return SyncSubscription(
      feedUrl: row.feedUrl,
      title: _title(row.title),
      addedAt: row.addedAt.toUtc().millisecondsSinceEpoch,
      removed: row.removed,
      updatedAt: row.updatedAt.toUtc().millisecondsSinceEpoch,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _episodeStateOf(String itemKey) async {
    final parts = parseEpisodeStateKey(itemKey);
    if (parts == null) return null;
    final (feedUrl, guid) = parts;
    if (!_validFeedUrl(feedUrl) || !_validGuid(feedUrl, guid)) return null;
    final row =
        await (_db.select(_db.episodeStates)
              ..where((s) => s.feedUrl.equals(feedUrl) & s.guid.equals(guid)))
            .getSingleOrNull();
    if (row == null) return null;
    return SyncEpisodeState(
      feedUrl: row.feedUrl,
      guid: row.guid,
      positionMs: max(0, row.positionMs),
      played: row.played,
      playedAt: row.playedAt?.toUtc().millisecondsSinceEpoch,
      updatedAt: row.updatedAt.toUtc().millisecondsSinceEpoch,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _queueOf() async {
    final meta = await _db.select(_db.queueMeta).getSingleOrNull();
    if (meta == null) return null;
    final projection = await _queueProjection();
    return SyncQueue(
      items: [
        for (final r in projection.sent)
          SyncQueueEntry(feedUrl: r.feedUrl, guid: r.guid),
      ],
      updatedAt: meta.updatedAt.toUtc().millisecondsSinceEpoch,
      deviceId: meta.deviceId,
    );
  }

  /// The local queue split into what goes to the server and what stays here
  /// (see [QueueProjection]).
  Future<QueueProjection> _queueProjection() async {
    final rows = await (_db.select(
      _db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get();
    final removed = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.removed.equals(true))).get())
        p.feedUrl,
    };
    return QueueProjection.of(
      rows,
      removedFeeds: removed,
      syncable: syncableQueueEntry,
    );
  }

  @override
  Future<bool> queueNotFullySynced() async =>
      (await _queueProjection()).retained.isNotEmpty ||
      (await _retainedRows()).isNotEmpty;

  /// The retained entries (see `SyncQueueRetained`) that are still in the
  /// queue and belong to a podcast that is not removed.
  Future<List<QueueItemRow>> _retainedRows() async {
    final keys = {
      for (final r in await _db.select(_db.syncQueueRetained).get())
        (r.feedUrl, r.guid),
    };
    if (keys.isEmpty) return const [];
    final removed = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.removed.equals(true))).get())
        p.feedUrl,
    };
    return [
      for (final r in await _db.select(_db.queueItems).get())
        if (keys.contains((r.feedUrl, r.guid)) && !removed.contains(r.feedUrl))
          r,
    ];
  }

  /// Forgets retained keys whose row left the queue (removed locally or
  /// pruned by a tombstone). Call it in a commit.
  Future<void> _pruneRetained() => _db.customUpdate(
    'DELETE FROM sync_queue_retained WHERE NOT EXISTS (SELECT 1 FROM '
    'queue_items q WHERE q.feed_url = sync_queue_retained.feed_url AND '
    'q.guid = sync_queue_retained.guid)',
    updates: {_db.syncQueueRetained},
  );

  /// Whether a queue entry can be sent at all (public: the queue repository
  /// stamps the queue only when what it sends changes).
  static bool syncableQueueEntry(String feedUrl, String guid) =>
      _validFeedUrl(feedUrl) && _validGuid(feedUrl, guid);

  Future<Object?> _settingOf(String name, String deviceId) async {
    if (!SyncedSettings.syncedKeys.contains(name)) return null;
    final raw = await _get(name);
    if (raw == null) return null;
    final Object? value;
    if (name == SyncedSettings.lastStation) {
      // null is a value here (nothing played last): only an unreadable text
      // is dropped.
      final stored = decodeStoredLastStation(raw);
      if (stored == null) return null;
      final station = stored.station;
      value = station == null ? null : lastStationToJson(station);
    } else {
      value = typedSetting(name, raw);
      if (value == null) return null;
    }
    final stamp = await (_db.select(
      _db.settingStamps,
    )..where((s) => s.key.equals(name))).getSingleOrNull();
    // A value without a stamp predates stamps: older than any real change.
    return SyncSetting(
      key: name,
      value: value,
      updatedAt: stamp?.updatedAt.toUtc().millisecondsSinceEpoch ?? 0,
      deviceId: stamp?.deviceId ?? deviceId,
    );
  }

  Future<Object?> _podcastSettingsOf(String feedUrl) async {
    if (!_validFeedUrl(feedUrl)) return null;
    final row = await (_db.select(
      _db.podcastPlaybackSettings,
    )..where((s) => s.feedUrl.equals(feedUrl))).getSingleOrNull();
    if (row == null || !_podcastSettingsValid(row)) return null;
    return SyncPodcastSettings(
      feedUrl: row.feedUrl,
      speed: row.speed,
      skipIntroSeconds: row.skipIntroSeconds,
      skipOutroSeconds: row.skipOutroSeconds,
      trimLevel: _trimLevelOf(row.trimLevel),
      voiceBoost: row.voiceBoost,
      skipSponsorChapters: row.skipSponsorChapters,
      autoTranscribe: _autoTranscribeOf(row.autoTranscribe),
      updatedAt: row.updatedAt.toUtc().millisecondsSinceEpoch,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _historyItemOf(String itemKey) async {
    final parts = parseEpisodeStateKey(itemKey);
    if (parts == null) return null;
    final (feedUrl, guid) = parts;
    final row =
        await (_db.select(_db.listeningHistory)
              ..where((h) => h.feedUrl.equals(feedUrl) & h.guid.equals(guid)))
            .getSingleOrNull();
    return row == null ? null : _historyOf(row);
  }

  /// The item of a history row, null when the server would refuse it.
  static SyncHistory? _historyOf(ListeningHistoryRow row) {
    // A removed entry is scrubbed locally (no enclosure): the server still
    // requires a URL there, so the tombstone sends its feed URL.
    final enclosure = row.removed && row.enclosureUrl.isEmpty
        ? row.feedUrl
        : row.enclosureUrl;
    if (!_validFeedUrl(row.feedUrl) ||
        !_validGuid(row.feedUrl, row.guid) ||
        !_validFeedUrl(enclosure) ||
        (row.imageUrl.isNotEmpty && !_validFeedUrl(row.imageUrl))) {
      return null;
    }
    return SyncHistory(
      feedUrl: row.feedUrl,
      guid: row.guid,
      listenedAt: max(0, row.listenedAt.toUtc().millisecondsSinceEpoch),
      episodeTitle: _title(row.episodeTitle),
      podcastTitle: _title(row.podcastTitle),
      imageUrl: row.imageUrl,
      enclosureUrl: enclosure,
      durationMs: max(0, row.durationMs),
      publishedAt: row.publishedAt == null
          ? null
          : max(0, row.publishedAt!.toUtc().millisecondsSinceEpoch),
      removed: row.removed,
      updatedAt: row.updatedAt.toUtc().millisecondsSinceEpoch,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _archiveItemOf(String itemKey) async {
    final parts = parseEpisodeStateKey(itemKey);
    if (parts == null) return null;
    final (feedUrl, guid) = parts;
    final row =
        await (_db.select(_db.episodeArchive)
              ..where((a) => a.feedUrl.equals(feedUrl) & a.guid.equals(guid)))
            .getSingleOrNull();
    return row == null ? null : _archiveOf(row);
  }

  /// The item of an archive row, null when the server would refuse it (the
  /// same checks as an episode state).
  static SyncEpisodeArchive? _archiveOf(EpisodeArchiveRow row) {
    // Everything the server checks: a refused item fails the whole request.
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    if (!_validFeedUrl(row.feedUrl) ||
        !_validGuid(row.feedUrl, row.guid) ||
        row.deviceId.isEmpty ||
        row.deviceId.runes.length > 64 ||
        _forbidden.hasMatch(row.deviceId) ||
        stamp < 0) {
      return null;
    }
    return SyncEpisodeArchive(
      feedUrl: row.feedUrl,
      guid: row.guid,
      archived: row.archived,
      updatedAt: row.updatedAt.toUtc().millisecondsSinceEpoch,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _smartListItemOf(String itemKey) async {
    final row = await (_db.select(
      _db.smartLists,
    )..where((l) => l.id.equals(itemKey))).getSingleOrNull();
    return row == null ? null : _smartListOf(row);
  }

  /// The item of a list row, null when the server would refuse it (the same
  /// checks: a refused item fails the whole request, so it is never sent).
  static SyncSmartList? _smartListOf(SmartListRow row) {
    final list = DriftSmartListRepository.fromRow(row);
    if (list == null || list.issues.isNotEmpty) return null;
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    if (row.deviceId.isEmpty ||
        row.deviceId.runes.length > 64 ||
        _forbidden.hasMatch(row.deviceId) ||
        stamp < 0) {
      return null;
    }
    // The size is one of the issues checked above (tooLarge).
    final definition = list.definition.toJson();
    return SyncSmartList(
      id: list.id,
      name: list.name,
      colour: SyncSmartListColour.fromJson(list.colour.name),
      definition: SyncSmartListDefinition.fromJson(definition),
      removed: list.removed,
      updatedAt: stamp,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _folderItemOf(String itemKey) async {
    final row = await (_db.select(
      _db.folders,
    )..where((f) => f.id.equals(itemKey))).getSingleOrNull();
    return row == null ? null : _folderOf(row);
  }

  /// The item of a folder row, null when the server would refuse it (the same
  /// checks: a refused item fails the whole request, so it is never sent).
  static SyncFolder? _folderOf(FolderRow row) {
    final folder = DriftFolderRepository.fromRow(row);
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    if (folder == null ||
        folder.issues.isNotEmpty ||
        !_deviceIdValid(row.deviceId) ||
        stamp < 0) {
      return null;
    }
    return SyncFolder(
      id: folder.id,
      name: folder.name,
      colour: SyncFolderColour.fromJson(folder.colour.name),
      icon: SyncFolderIcon.fromJson(folder.icon.name),
      position: folder.position,
      removed: folder.removed,
      updatedAt: stamp,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _episodeSortItemOf(String itemKey) async {
    final row = await (_db.select(
      _db.podcastEpisodeSorts,
    )..where((e) => e.feedUrl.equals(itemKey))).getSingleOrNull();
    return row == null ? null : _episodeSortOf(row);
  }

  /// The item of an episode order row, null when the server would refuse it.
  static SyncEpisodeSort? _episodeSortOf(PodcastEpisodeSortRow row) {
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    final sort = row.sort == null
        ? null
        : SyncEpisodeSortSort.values.asNameMap()[row.sort];
    if (!isSyncableMembershipUrl(row.feedUrl) ||
        (row.sort != null && sort == null) ||
        !_deviceIdValid(row.deviceId) ||
        stamp < 0) {
      return null;
    }
    return SyncEpisodeSort(
      feedUrl: row.feedUrl,
      sort: sort,
      updatedAt: stamp,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _radioFavouriteItemOf(String itemKey) async {
    final row = await (_db.select(
      _db.radioFavourites,
    )..where((f) => f.stationId.equals(itemKey))).getSingleOrNull();
    return row == null ? null : _radioFavouriteOf(row);
  }

  /// The item of a favourite station row (a tombstone carries the whole
  /// snapshot too), null when the server would refuse it.
  static SyncRadioFavourite? _radioFavouriteOf(RadioFavouriteRow row) {
    final station = DriftRadioFavouritesRepository.fromRow(row);
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    if (station == null ||
        station.issues.isNotEmpty ||
        !_deviceIdValid(row.deviceId) ||
        stamp < 0) {
      return null;
    }
    return SyncRadioFavourite(
      stationId: station.id,
      name: station.name,
      streamUrl: station.streamUrl,
      favicon: station.favicon,
      countryCode: station.countryCode,
      languages: station.languages,
      hls: station.hls,
      position: station.position,
      removed: row.removed,
      updatedAt: stamp,
      deviceId: row.deviceId,
    );
  }

  Future<Object?> _podcastFolderItemOf(String itemKey) async {
    final row = await (_db.select(
      _db.podcastFolders,
    )..where((m) => m.feedUrl.equals(itemKey))).getSingleOrNull();
    return row == null ? null : _podcastFolderOf(row);
  }

  /// The item of a membership row, null when the server would refuse it.
  static SyncPodcastFolder? _podcastFolderOf(PodcastFolderRow row) {
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    final folderId = row.folderId;
    if (!isSyncableMembershipUrl(row.feedUrl) ||
        (folderId != null && !isCanonicalUuid(folderId)) ||
        !_deviceIdValid(row.deviceId) ||
        stamp < 0) {
      return null;
    }
    return SyncPodcastFolder(
      feedUrl: row.feedUrl,
      folderId: folderId,
      updatedAt: stamp,
      deviceId: row.deviceId,
    );
  }

  static bool _deviceIdValid(String id) =>
      id.isNotEmpty && id.runes.length <= 64 && !_forbidden.hasMatch(id);

  Future<Object?> _bookmarkItemOf(String itemKey) async {
    final row = await (_db.select(
      _db.bookmarks,
    )..where((k) => k.id.equals(itemKey))).getSingleOrNull();
    return row == null ? null : _bookmarkOf(row);
  }

  /// The item of a bookmark row, null when the server would refuse it (the
  /// same checks: a refused item fails the whole request, so it is never sent).
  static SyncBookmark? _bookmarkOf(BookmarkRow row) {
    // A bookmark on a file of My files never leaves the device (S4), even if
    // an outbox row for it got there some other way.
    if (isLocalFeedUrl(row.feedUrl)) return null;
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    final created = row.createdAt.toUtc().millisecondsSinceEpoch;
    if (!_bookmarkValues(
          id: row.id,
          feedUrl: row.feedUrl,
          guid: row.guid,
          positionMs: row.positionMs,
          note: row.note,
          deviceId: row.deviceId,
        ) ||
        stamp < 0 ||
        created < 0) {
      return null;
    }
    return SyncBookmark(
      id: row.id,
      feedUrl: row.feedUrl,
      guid: row.guid,
      positionMs: row.positionMs,
      note: row.note,
      createdAt: created,
      removed: row.removed,
      updatedAt: stamp,
      deviceId: row.deviceId,
    );
  }

  /// Whether the server accepts these bookmark values.
  static bool _bookmarkValues({
    required String id,
    required String feedUrl,
    required String guid,
    required int positionMs,
    required String note,
    required String deviceId,
  }) =>
      !guidHasUserInfo(guid) &&
      bookmarkIssues(
        id: id,
        feedUrl: feedUrl,
        guid: guid,
        positionMs: positionMs,
        note: note,
      ).isEmpty &&
      deviceId.isNotEmpty &&
      deviceId.runes.length <= 64 &&
      !_forbidden.hasMatch(deviceId);

  Future<GeneratedTranscriptRow?> _transcriptRow(String id) => (_db.select(
    _db.generatedTranscripts,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<Object?> _generatedTranscriptItemOf(String itemKey) async {
    final row = await _transcriptRow(itemKey);
    if (row == null || (!row.removed && !row.downloaded)) return null;
    return _generatedTranscriptOf(row);
  }

  static final _sha256Form = RegExp(r'^[0-9a-f]{64}$');

  /// Whether the server accepts these values of a generated transcript.
  static bool _transcriptValues({
    required String id,
    required String feedUrl,
    required String guid,
    required int size,
    required String sha256,
  }) =>
      _validFeedUrl(feedUrl) &&
      _validGuid(feedUrl, guid) &&
      size >= 0 &&
      size <= transcriptMaxBytes &&
      _sha256Form.hasMatch(sha256) &&
      id == generatedTranscriptId(Uri.parse(feedUrl), guid);

  /// The item of a generated transcript row, null when the server would
  /// refuse it.
  static SyncGeneratedTranscript? _generatedTranscriptOf(
    GeneratedTranscriptRow row,
  ) {
    final stamp = row.updatedAt.toUtc().millisecondsSinceEpoch;
    final created = row.createdAt.toUtc().millisecondsSinceEpoch;
    if (!_transcriptValues(
          id: row.id,
          feedUrl: row.feedUrl,
          guid: row.guid,
          size: row.size,
          sha256: row.sha256,
        ) ||
        !_deviceIdValid(row.deviceId) ||
        stamp < 0 ||
        created < 0) {
      return null;
    }
    return SyncGeneratedTranscript(
      id: row.id,
      feedUrl: row.feedUrl,
      guid: row.guid,
      language: transcriptLabel(row.language, 16),
      model: transcriptLabel(row.model, 64),
      size: row.size,
      sha256: row.sha256,
      createdAt: created,
      removed: row.removed,
      updatedAt: stamp,
      deviceId: row.deviceId,
      platform: _platformOf(row.originPlatform),
    );
  }

  static SyncGeneratedTranscriptPlatform? _platformOf(String? name) {
    for (final p in SyncGeneratedTranscriptPlatform.values) {
      if (p.value == name) return p;
    }
    return null;
  }

  Future<Object?> _statsItemOf(String itemKey, String deviceId) async {
    final parts = parseStatsKey(itemKey);
    // Only this device's counters are ever sent.
    if (parts == null || parts.$3 != deviceId) return null;
    final (day, feedUrl, device) = parts;
    final row =
        await (_db.select(_db.listeningStats)..where(
              (r) =>
                  r.day.equals(day) &
                  r.feedUrl.equals(feedUrl) &
                  r.deviceId.equals(device),
            ))
            .getSingleOrNull();
    return row == null ? null : _statOf(row);
  }

  /// The item of a counters row, null when the server would refuse it.
  static SyncListeningStat? _statOf(ListeningStatRow row) {
    if (!_validStat(
      row.day,
      row.feedUrl,
      row.deviceId,
      row.listenedMs,
      row.speedSavedMs,
      row.skipSavedMs,
      row.trimSavedMs,
    )) {
      return null;
    }
    // The server refuses a negative stamp.
    if (row.updatedAt.toUtc().millisecondsSinceEpoch < 0) return null;
    return SyncListeningStat(
      day: row.day,
      feedUrl: row.feedUrl,
      deviceId: row.deviceId,
      listenedMs: row.listenedMs,
      speedSavedMs: row.speedSavedMs,
      skipSavedMs: row.skipSavedMs,
      trimSavedMs: row.trimSavedMs,
      updatedAt: row.updatedAt.toUtc().millisecondsSinceEpoch,
    );
  }

  /// The largest integer every JSON client reads exactly (2^53 - 1).
  static const _maxStatMs = 9007199254740991;

  /// The server's rules for a counters row: a real calendar day from
  /// 2000-01-01, a feed URL like history's, a device id of 1 to 64
  /// characters, counters from 0 to 2^53 - 1.
  static bool _validStat(
    String day,
    String feedUrl,
    String deviceId,
    int listenedMs,
    int speedSavedMs,
    int skipSavedMs,
    int trimSavedMs,
  ) {
    final date = parseStatsDay(day);
    return date != null &&
        date.year >= 2000 &&
        _validFeedUrl(feedUrl) &&
        deviceId.isNotEmpty &&
        deviceId.runes.length <= 64 &&
        !_forbidden.hasMatch(deviceId) &&
        [
          listenedMs,
          speedSavedMs,
          skipSavedMs,
          trimSavedMs,
        ].every((v) => v >= 0 && v <= _maxStatMs);
  }

  /// Whether the stored values are ones the server accepts.
  static bool _podcastSettingsValid(PodcastPlaybackSettingsRow row) =>
      _podcastSpeed(row.speed) &&
      isSkipSeconds(row.skipIntroSeconds) &&
      isSkipSeconds(row.skipOutroSeconds) &&
      (row.trimLevel == null || _trimLevelOf(row.trimLevel) != null) &&
      (row.autoTranscribe == null ||
          _autoTranscribeOf(row.autoTranscribe) != null);

  static SyncPodcastSettingsAutoTranscribe? _autoTranscribeOf(String? name) {
    for (final choice in SyncPodcastSettingsAutoTranscribe.values) {
      if (choice.value == name) return choice;
    }
    return null;
  }

  static SyncPodcastSettingsTrimLevel? _trimLevelOf(String? name) {
    for (final level in SyncPodcastSettingsTrimLevel.values) {
      if (level.value == name) return level;
    }
    return null;
  }

  /// Whether [speed] is null (the global speed) or 0.5 to 3.0 in 0.1 steps.
  static bool _podcastSpeed(num? speed) {
    if (speed == null) return true;
    final v = speed.toDouble();
    if (!v.isFinite || v < minSpeed || v > maxSpeed) return false;
    return (normalizeSpeed(v) - v).abs() < 1e-9;
  }

  /// The JSON value of a stored setting, null when it is not valid.
  static Object? typedSetting(String name, String raw) {
    switch (name) {
      case SyncedSettings.speed:
        final v = double.tryParse(raw);
        return v != null && v >= minSpeed && v <= maxSpeed ? v : null;
      case SyncedSettings.skipBack:
        final v = int.tryParse(raw);
        return v != null && skipBackOptions.contains(v) ? v : null;
      case SyncedSettings.skipForward:
        final v = int.tryParse(raw);
        return v != null && skipForwardOptions.contains(v) ? v : null;
      case SyncedSettings.autoplayQueue:
      case SyncedSettings.continueWithPodcast:
        return switch (raw) {
          'true' => true,
          'false' => false,
          _ => null,
        };
      case SyncedSettings.headsetButtons:
        return HeadsetButtonsMode.values.asNameMap().containsKey(raw)
            ? raw
            : null;
      case SyncedSettings.defaultEpisodeSort:
        return parseEpisodeSort(raw)?.name;
    }
    return null;
  }

  /// The stored string for a setting received from the server, null when the
  /// value is not valid for it.
  static String? _storedSetting(String name, Object? value) {
    switch (name) {
      case SyncedSettings.speed:
        if (value is! num) return null;
        final v = value.toDouble();
        if (!v.isFinite || v < minSpeed || v > maxSpeed) return null;
        return normalizeSpeed(v).toString();
      case SyncedSettings.skipBack:
        return _option(value, skipBackOptions);
      case SyncedSettings.skipForward:
        return _option(value, skipForwardOptions);
      case SyncedSettings.autoplayQueue:
      case SyncedSettings.continueWithPodcast:
        return value is bool ? '$value' : null;
      case SyncedSettings.headsetButtons:
        return value is String &&
                HeadsetButtonsMode.values.asNameMap().containsKey(value)
            ? value
            : null;
      case SyncedSettings.defaultEpisodeSort:
        return value is String ? parseEpisodeSort(value)?.name : null;
    }
    return null;
  }

  static String? _option(Object? value, List<int> options) {
    if (value is! num || value != value.truncate()) return null;
    return options.contains(value.toInt()) ? '${value.toInt()}' : null;
  }

  // The limits of the server (`server/internal/httpapi/sync.go`): an item it
  // would refuse fails the whole request, so such items are never sent.

  // Whitespace, C0 and C1 control characters: Go's unicode.IsControl on the
  // server covers U+0080 to U+009F too (U+0085 included), which Dart's \s
  // does not.
  static final _forbidden = RegExp(r'[\s\u0000-\u001f\u007f-\u009f]');

  static bool _validFeedUrl(String url) => isSyncableFeedUrl(url);

  /// Besides the server's limits: a GUID with credentials in it (a fallback
  /// identifier made of the audio URL, S8 of `odd/tasks/build-22.md`) is never
  /// synced. Every kind that names an episode checks it here, so the item is
  /// dropped from the outbox and stays on this device; a queue entry becomes a
  /// retained one ([QueueProjection]), which a remote queue never deletes.
  static bool _validGuid(String feedUrl, String guid) {
    if (guidHasUserInfo(guid)) return false;
    final guidBytes = utf8.encode(guid).length;
    return guidBytes >= 1 &&
        guidBytes <= 1024 &&
        !guid.contains('\u0000') &&
        utf8.encode(feedUrl).length + guidBytes <= 2500;
  }

  static String _title(String title) {
    final clean = title.replaceAll('\u0000', '');
    final runes = clean.runes.toList();
    return runes.length <= 512 ? clean : String.fromCharCodes(runes.take(512));
  }

  /// Removes exactly the rows that were sent (generations are never reused,
  /// so a row queued again meanwhile stays).
  Future<void> _clearSent(List<_Sent> rows) => _write(() => _deleteRows(rows));

  /// The deletes themselves, for use inside a commit.
  Future<void> _deleteRows(List<_Sent> rows) => _db.batch((batch) {
    for (final r in rows) {
      batch.deleteWhere(
        _db.syncOutbox,
        (o) =>
            o.kind.equals(r.kind) &
            o.itemKey.equals(r.itemKey) &
            o.enqueuedAt.equals(r.enqueuedAt),
      );
    }
  });

  // --- applying ---------------------------------------------------------------

  Future<void> _applyPage(
    SyncResponse response,
    _Chunk chunk,
    bool replay,
    bool capable,
    bool radio,
  ) async {
    final sent = chunk.generations;
    final effects = await _write(() async {
      final own = _deviceId;
      final queued = {
        for (final r in await _db.select(_db.syncOutbox).get())
          _sentKey(r.kind, r.itemKey): r.enqueuedAt,
      };
      // An item of this device that was sent in this run: the server's stored
      // version is authoritative (it may have clamped the stamp), unless the
      // item was changed again after it was sent.
      bool adopt(String kind, String itemKey, String deviceId) {
        if (deviceId != own) return false;
        final key = _sentKey(kind, itemKey);
        final generation = sent[key];
        if (generation == null) return false;
        final waiting = queued[key];
        return waiting == null || waiting <= generation;
      }

      final effects = _Effects();
      final pulled = response.changes;
      await _applyChanges(
        SyncChanges(
          subscriptions: pulled.subscriptions,
          episodeStates: pulled.episodeStates,
          queue: pulled.queue,
          settings: pulled.settings,
          podcastSettings: pulled.podcastSettings,
          history: pulled.history,
          listeningStats: pulled.listeningStats,
          episodeArchive: pulled.episodeArchive,
          smartList: pulled.smartList,
          bookmark: pulled.bookmark,
          folder: pulled.folder,
          podcastFolder: pulled.podcastFolder,
          episodeSort: pulled.episodeSort,
          radioFavourite: pulled.radioFavourite,
          generatedTranscript: pulled.generatedTranscript,
        ),
        effects,
        adopt,
        queueKeys: chunk.queueKeys,
        replay: replay,
      );
      await _put(SyncKeys.cursor, response.cursor);
      // Level 10 (the episode orders) is only reached by answers that list the
      // capability: one that does not would not have returned them, and the
      // cursor moves past what it left out.
      final level = await _get(SyncKeys.historyPulled);
      final gap = await _get(SyncKeys.episodeSortGap) != null;
      if (capable) {
        if (gap && !replay) {
          // The rollback is over: pull everything once more, next run.
          await _put(SyncKeys.historyPulled, '9');
          await _delete(SyncKeys.episodeSortReplayDirty);
          _replayAbandoned = true;
        } else if (replay &&
            !response.more &&
            await _get(SyncKeys.episodeSortReplayDirty) != null) {
          // Every page of a replay must come from a server that lists the
          // capability: one did not, so this one is not complete.
          await _put(SyncKeys.historyPulled, '9');
          await _delete(SyncKeys.episodeSortReplayDirty);
          _replayAbandoned = true;
        } else {
          // Only a replay (or a build already at the level) reaches it: the
          // later exchanges of a pass whose replay was abandoned are ordinary
          // pulls and leave the lowered level alone.
          if (replay || level == SyncKeys.fullPullLevel) {
            await _put(SyncKeys.historyPulled, SyncKeys.fullPullLevel);
          }
          if (replay && !response.more) {
            await _delete(SyncKeys.episodeSortGap);
          }
        }
      } else {
        if (replay) await _put(SyncKeys.episodeSortReplayDirty, '1');
        if (level == SyncKeys.fullPullLevel) {
          await _put(SyncKeys.episodeSortGap, '1');
        }
      }
      // Favourite stations, like the orders above: an answer without the
      // capability did not return them and the cursor moves past them.
      final radioPulled = await _get(SyncKeys.radioPulled) != null;
      if (radio) {
        if (replay) {
          if (!response.more) {
            if (await _get(SyncKeys.radioReplayDirty) != null) {
              // A page of this replay came from a server without the
              // capability: pull everything once more, next run.
              await _delete(SyncKeys.radioReplayDirty);
              await _put(SyncKeys.historyPulled, '9');
              _replayAbandoned = true;
            } else {
              await _put(SyncKeys.radioPulled, '1');
            }
          }
        } else if (!radioPulled) {
          // First answer that lists it (a server upgrade or the end of a
          // rollback): the favourites it holds may be behind the cursor. The
          // replay that starts next run is a clean one.
          await _delete(SyncKeys.radioReplayDirty);
          await _put(SyncKeys.historyPulled, '9');
          _replayAbandoned = true;
        }
      } else {
        if (replay) await _put(SyncKeys.radioReplayDirty, '1');
        if (radioPulled) await _delete(SyncKeys.radioPulled);
      }
      if (replay) {
        if (response.more) {
          await _put(SyncKeys.fullPullInProgress, '1');
        } else {
          await _delete(SyncKeys.fullPullInProgress);
        }
      }
      return effects;
    });
    _toFetch.addAll(effects.fetch);
    await afterCommit?.call();
    await _afterApplied(effects);
  }

  /// What a committed set of applied changes leaves to do outside the
  /// database: the files of removed transcripts and the downloads and login of
  /// podcasts unsubscribed elsewhere.
  Future<void> _afterApplied(_Effects effects) async {
    await _deleteRemovedTranscripts(effects.removedTranscripts);
    final cleanup = _onRemoteUnsubscribed;
    if (cleanup == null) return;
    for (final MapEntry(key: feed, value: revision)
        in effects.unsubscribed.entries) {
      try {
        await cleanup(Uri.parse(feed), revision);
      } catch (_) {
        // The tombstone is stored; start-up removes leftover downloads.
      }
    }
  }

  /// Merges every item of [changes], kind by kind, in a transaction already
  /// open. [record] hears the outcome of each item with its outbox key.
  Future<void> _applyChanges(
    SyncChanges changes,
    _Effects effects,
    bool Function(String, String, String) adopt, {
    required Set<(String, String)> queueKeys,
    required bool replay,
    void Function(String kind, String itemKey, MergeOutcome outcome)? record,
  }) async {
    String feed(String url) => _normalizedFeed(url) ?? url;
    for (final s in changes.subscriptions ?? const <SyncSubscription>[]) {
      final o = await _applySubscription(s, effects, adopt);
      record?.call(SyncKind.subscription, feed(s.feedUrl), o);
    }
    for (final s in changes.episodeStates ?? const <SyncEpisodeState>[]) {
      final o = await _applyEpisodeState(s, adopt);
      record?.call(
        SyncKind.episodeState,
        episodeStateKey(feed(s.feedUrl), s.guid),
        o,
      );
    }
    if (changes.queue case final queue?) {
      final o = await _applyQueue(queue, adopt, queueKeys);
      record?.call(SyncKind.queue, '', o);
    }
    for (final s in changes.settings ?? const <SyncSetting>[]) {
      final o = await _applySetting(s, adopt);
      record?.call(SyncKind.setting, s.key, o);
    }
    // A server from before this kind sends no key: none.
    for (final s in changes.podcastSettings ?? const <SyncPodcastSettings>[]) {
      final o = await _applyPodcastSettings(s, adopt, replay);
      record?.call(SyncKind.podcastSettings, feed(s.feedUrl), o);
    }
    for (final h in changes.history ?? const <SyncHistory>[]) {
      final o = await _applyHistory(h, adopt);
      record?.call(
        SyncKind.history,
        episodeStateKey(feed(h.feedUrl), h.guid),
        o,
      );
    }
    for (final r in changes.listeningStats ?? const <SyncListeningStat>[]) {
      final o = await _applyStat(r, adopt, replay);
      record?.call(
        SyncKind.listeningStats,
        statsKey(r.day, feed(r.feedUrl), r.deviceId),
        o,
      );
    }
    // A server from before this kind sends no key: none.
    for (final a in changes.episodeArchive ?? const <SyncEpisodeArchive>[]) {
      final o = await _applyArchive(a, adopt);
      record?.call(
        SyncKind.episodeArchive,
        episodeStateKey(feed(a.feedUrl), a.guid),
        o,
      );
    }
    // A server from before this kind sends no key: none.
    for (final l in changes.smartList ?? const <SyncSmartList>[]) {
      final o = await _applySmartList(l, adopt, replay);
      record?.call(SyncKind.smartList, l.id, o);
    }
    // Likewise for a server from before bookmarks.
    for (final k in changes.bookmark ?? const <SyncBookmark>[]) {
      final o = await _applyBookmark(k, adopt);
      record?.call(SyncKind.bookmark, k.id, o);
    }
    // Likewise for a server from before folders: folders, then memberships.
    for (final f in changes.folder ?? const <SyncFolder>[]) {
      final o = await _applyFolder(f, adopt);
      record?.call(SyncKind.folder, f.id, o);
    }
    for (final m in changes.podcastFolder ?? const <SyncPodcastFolder>[]) {
      final o = await _applyPodcastFolder(m, adopt);
      record?.call(SyncKind.podcastFolder, feed(m.feedUrl), o);
    }
    // Likewise for a server from before episode orders.
    for (final e in changes.episodeSort ?? const <SyncEpisodeSort>[]) {
      final o = await _applyEpisodeSort(e, adopt);
      record?.call(SyncKind.episodeSort, feed(e.feedUrl), o);
    }
    // Likewise for a server from before favourite stations.
    for (final f in changes.radioFavourite ?? const <SyncRadioFavourite>[]) {
      final o = await _applyRadioFavourite(f, adopt);
      record?.call(SyncKind.radioFavourite, f.stationId, o);
    }
    // Likewise for a server from before generated transcripts.
    for (final g
        in changes.generatedTranscript ?? const <SyncGeneratedTranscript>[]) {
      final o = await _applyGeneratedTranscript(g, adopt, effects);
      record?.call(SyncKind.generatedTranscript, g.id, o);
    }
  }

  static String _sentKey(String kind, String itemKey) => '$kind\u0000$itemKey';

  /// Whether the remote pair beats the local one: later `updated_at`, or the
  /// same with the greater `device_id`. No local pair is older than anything.
  static bool _wins(
    bool adopted,
    int updatedAt,
    String deviceId,
    DateTime? localAt,
    String? localDevice, {
    bool replay = false,
  }) {
    // During the replay of a level bump the very same stamp may fill the
    // fields the older level did not carry; older stamps never win.
    if (replay &&
        localAt != null &&
        localAt.toUtc().millisecondsSinceEpoch == updatedAt &&
        localDevice == deviceId) {
      return true;
    }
    if (!adopted) return _beats(updatedAt, deviceId, localAt, localDevice);
    // Adopting our own item back: anything but the very same stamp.
    return localAt == null ||
        localAt.toUtc().millisecondsSinceEpoch != updatedAt ||
        localDevice != deviceId;
  }

  static bool _beats(
    int updatedAt,
    String deviceId,
    DateTime? localAt,
    String? localDevice,
  ) {
    if (localAt == null) return true;
    final local = localAt.toUtc().millisecondsSinceEpoch;
    if (updatedAt != local) return updatedAt > local;
    return deviceId.compareTo(localDevice!) > 0;
  }

  static DateTime _time(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  /// The normalized form of a feed URL that came from the server, null when
  /// it is not an http(s) URL with a host or carries credentials (userinfo):
  /// that is checked on the raw URL, because normalizing strips it and the
  /// item would then overwrite the row of the credential-free URL.
  static String? normalizedFeed(String url) => _normalizedFeed(url);

  static String? _normalizedFeed(String url) {
    // A literal '@' in the authority (between "//" and the next "/", "?" or
    // "#") is userinfo, even an empty one; in the path or query it is data.
    final authority = RegExp(r'^[^:/?#]+://([^/?#]*)')
        .firstMatch(url)
        ?.group(1);
    if (authority != null && authority.contains('@')) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    return normalizeFeedUrl(uri).toString();
  }

  Future<MergeOutcome> _applySubscription(
    SyncSubscription s,
    _Effects effects,
    bool Function(String, String, String) adopt,
  ) async {
    final feedUrl = _normalizedFeed(s.feedUrl);
    if (feedUrl == null) return MergeOutcome.skipped;
    final local = await (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(feedUrl))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.subscription, feedUrl, s.deviceId),
      s.updatedAt,
      s.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    if (local == null) {
      await _db
          .into(_db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: feedUrl,
              title: decodeHtmlEntities(s.title),
              type: PodcastType.episodic.name,
              addedAt: _time(s.addedAt),
              removed: Value(s.removed),
              updatedAt: _time(s.updatedAt),
              deviceId: s.deviceId,
            ),
          );
    } else {
      await (_db.update(
        _db.podcasts,
      )..where((p) => p.feedUrl.equals(feedUrl))).write(
        PodcastsCompanion(
          title: s.removed
              ? const Value.absent()
              : Value(decodeHtmlEntities(s.title)),
          addedAt: Value(_time(s.addedAt)),
          removed: Value(s.removed),
          updatedAt: Value(_time(s.updatedAt)),
          deviceId: Value(s.deviceId),
          usesCredentials: s.removed
              ? const Value(false)
              : const Value.absent(),
          // A refresh that started before this must not overwrite it.
          revision: Value(local.revision + 1),
        ),
      );
    }
    // Unified search: the episode index holds the subscribed podcasts only.
    // A new or returning subscription may already have stored episodes (a
    // tombstone keeps them; History or a download can store one without a
    // podcast row), so its rows come now (the fetch below refreshes them); a
    // removal drops them.
    if (s.removed) {
      await _db.unindexEpisodes(feedUrl);
    } else if (local == null || local.removed) {
      await _db.reindexEpisodes(feedUrl);
    }
    if (!s.removed) {
      if (local == null || local.removed) effects.fetch.add(feedUrl);
      return local == null ? MergeOutcome.added : MergeOutcome.updated;
    }
    // Like unsubscribe: the episodes and states stay, the queue rows go (the
    // downloads and the saved login are cleaned up after the commit). The
    // queue is not re-stamped: this follows from the remote change.
    final dropped = await (_db.delete(
      _db.queueItems,
    )..where((q) => q.feedUrl.equals(feedUrl))).go();
    if (dropped > 0) await _db.renumberQueue();
    if (local != null && !local.removed) {
      effects.unsubscribed[feedUrl] = local.revision + 1;
    }
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  Future<MergeOutcome> _applyEpisodeState(
    SyncEpisodeState s,
    bool Function(String, String, String) adopt,
  ) async {
    final feedUrl = _normalizedFeed(s.feedUrl);
    // From an older or self-hosted server: never stored here (S8 of build 22),
    // the progress of this device for it stays as it is.
    if (feedUrl == null || s.guid.isEmpty || guidHasUserInfo(s.guid)) {
      return MergeOutcome.skipped;
    }
    final local =
        await (_db.select(_db.episodeStates)
              ..where((r) => r.feedUrl.equals(feedUrl) & r.guid.equals(s.guid)))
            .getSingleOrNull();
    if (!_wins(
      adopt(
        SyncKind.episodeState,
        episodeStateKey(feedUrl, s.guid),
        s.deviceId,
      ),
      s.updatedAt,
      s.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.episodeStates)
        .insertOnConflictUpdate(
          EpisodeStatesCompanion.insert(
            feedUrl: feedUrl,
            guid: s.guid,
            positionMs: Value(max(0, s.positionMs)),
            played: Value(s.played),
            playedAt: Value(s.playedAt == null ? null : _time(s.playedAt!)),
            updatedAt: _time(s.updatedAt),
            deviceId: s.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  Future<MergeOutcome> _applyQueue(
    SyncQueue q,
    bool Function(String, String, String) adopt,
    Set<(String, String)> sentKeys,
  ) async {
    final local = await _db.select(_db.queueMeta).getSingleOrNull();
    final ours = adopt(SyncKind.queue, '', q.deviceId);
    if (ours && sentKeys.isNotEmpty) {
      // The server stored the queue this device sent: those entries are
      // uploaded, so they are no longer retained.
      for (final (feedUrl, guid) in sentKeys) {
        await (_db.delete(
          _db.syncQueueRetained,
        )..where((r) => r.feedUrl.equals(feedUrl) & r.guid.equals(guid))).go();
      }
    }
    if (!_wins(
      ours,
      q.updatedAt,
      q.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    final seen = <(String, String)>{};
    final entries = <(String, String)>[];
    for (final e in q.items) {
      final feedUrl = _normalizedFeed(e.feedUrl);
      // An entry with credentials in its guid (from an older or self-hosted
      // server) is ignored; the local one, if any, is retained below.
      if (feedUrl == null ||
          e.guid.isEmpty ||
          guidHasUserInfo(e.guid) ||
          !seen.add((feedUrl, e.guid))) {
        continue;
      }
      entries.add((feedUrl, e.guid));
    }
    // What never left this device (entries the server would refuse, and the
    // overflow tail) is not part of the remote queue and is never deleted by
    // it; it follows the remote order.
    // Everything retained before (the persistent set) or by this projection
    // of the local queue, which the remote one does not itself carry.
    final localRows = await (_db.select(
      _db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get();
    final kept = {
      for (final r in await _db.select(_db.syncQueueRetained).get())
        (r.feedUrl, r.guid),
      for (final r in (await _queueProjection()).retained) (r.feedUrl, r.guid),
    };
    final removedFeeds = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.removed.equals(true))).get())
        p.feedUrl,
    };
    final retained = [
      for (final r in localRows)
        if (kept.contains((r.feedUrl, r.guid)) &&
            !removedFeeds.contains(r.feedUrl) &&
            !seen.contains((r.feedUrl, r.guid)))
          r,
    ];
    await _db.delete(_db.syncQueueRetained).go();
    await _db.batch((batch) {
      batch.insertAll(_db.syncQueueRetained, [
        for (final r in retained)
          SyncQueueRetainedCompanion.insert(feedUrl: r.feedUrl, guid: r.guid),
      ]);
    });
    await _db.delete(_db.queueItems).go();
    final now = _clock().toUtc();
    // Entries that stay here keep the time they were added; the remote
    // ones are stamped now.
    final addedAt = {
      for (final r in localRows)
        if (isLocalFeedUrl(r.feedUrl)) (r.feedUrl, r.guid): r.addedAt,
      for (final r in retained) (r.feedUrl, r.guid): r.addedAt,
    };
    // The entries of My files are the device's own: the remote queue never
    // drops them, and they stay after the episode they followed.
    final order = QueueProjection.placeLocalEntries(localRows, [
      ...entries,
      for (final r in retained) (r.feedUrl, r.guid),
    ]);
    await _db.batch((batch) {
      batch.insertAll(_db.queueItems, [
        for (final (i, (feedUrl, guid)) in order.indexed)
          QueueItemsCompanion.insert(
            feedUrl: feedUrl,
            guid: guid,
            position: i,
            addedAt: addedAt[(feedUrl, guid)] ?? now,
          ),
      ]);
    });
    // Entries of a podcast that is unsubscribed here stay out (a tombstone
    // from the same response may have come first).
    final dropped = await _db.customUpdate(
      'DELETE FROM queue_items WHERE feed_url IN '
      '(SELECT feed_url FROM podcasts WHERE removed = 1)',
      updates: {_db.queueItems},
    );
    if (dropped > 0) await _db.renumberQueue();
    await _db
        .into(_db.queueMeta)
        .insertOnConflictUpdate(
          QueueMetaCompanion.insert(
            id: const Value(1),
            updatedAt: _time(q.updatedAt),
            deviceId: q.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  Future<MergeOutcome> _applySetting(
    SyncSetting s,
    bool Function(String, String, String) adopt,
  ) async {
    if (!SyncedSettings.syncedKeys.contains(s.key)) {
      return MergeOutcome.skipped;
    }
    final stored = s.key == SyncedSettings.lastStation
        ? storedLastStation(s.value)
        : _storedSetting(s.key, s.value);
    if (stored == null) return MergeOutcome.skipped;
    final stamp = await (_db.select(
      _db.settingStamps,
    )..where((r) => r.key.equals(s.key))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.setting, s.key, s.deviceId),
      s.updatedAt,
      s.deviceId,
      stamp?.updatedAt,
      stamp?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _put(s.key, stored);
    await _db
        .into(_db.settingStamps)
        .insertOnConflictUpdate(
          SettingStampsCompanion.insert(
            key: s.key,
            updatedAt: _time(s.updatedAt),
            deviceId: s.deviceId,
          ),
        );
    return stamp == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  Future<MergeOutcome> _applyPodcastSettings(
    SyncPodcastSettings s,
    bool Function(String, String, String) adopt,
    bool replay,
  ) async {
    final feedUrl = _normalizedFeed(s.feedUrl);
    if (feedUrl == null ||
        !_podcastSpeed(s.speed) ||
        !isSkipSeconds(s.skipIntroSeconds) ||
        !isSkipSeconds(s.skipOutroSeconds)) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.podcastPlaybackSettings,
    )..where((r) => r.feedUrl.equals(feedUrl))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.podcastSettings, feedUrl, s.deviceId),
      s.updatedAt,
      s.deviceId,
      local?.updatedAt,
      local?.deviceId,
      replay: replay,
    )) {
      return MergeOutcome.skipped;
    }
    final speed = s.speed;
    await _db
        .into(_db.podcastPlaybackSettings)
        .insertOnConflictUpdate(
          PodcastPlaybackSettingsCompanion.insert(
            feedUrl: feedUrl,
            speed: Value(
              speed == null ? null : normalizeSpeed(speed.toDouble()),
            ),
            skipIntroSeconds: Value(s.skipIntroSeconds),
            skipOutroSeconds: Value(s.skipOutroSeconds),
            trimLevel: Value(s.trimLevel?.value),
            voiceBoost: Value(s.voiceBoost),
            skipSponsorChapters: Value(s.skipSponsorChapters),
            autoTranscribe: Value(s.autoTranscribe?.value),
            updatedAt: _time(s.updatedAt),
            deviceId: s.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  Future<MergeOutcome> _applyHistory(
    SyncHistory h,
    bool Function(String, String, String) adopt,
  ) async {
    final feedUrl = _normalizedFeed(h.feedUrl);
    final enclosure = Uri.tryParse(h.enclosureUrl);
    if (feedUrl == null ||
        !_validGuid(feedUrl, h.guid) ||
        enclosure == null ||
        !enclosure.hasScheme) {
      return MergeOutcome.skipped;
    }
    final local =
        await (_db.select(_db.listeningHistory)
              ..where((r) => r.feedUrl.equals(feedUrl) & r.guid.equals(h.guid)))
            .getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.history, episodeStateKey(feedUrl, h.guid), h.deviceId),
      h.updatedAt,
      h.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    final publishedAt = h.publishedAt;
    await _db
        .into(_db.listeningHistory)
        .insertOnConflictUpdate(
          ListeningHistoryCompanion.insert(
            feedUrl: feedUrl,
            guid: h.guid,
            listenedAt: _time(h.listenedAt),
            // A removed entry keeps no snapshot, whoever removed it.
            episodeTitle: h.removed ? '' : h.episodeTitle,
            podcastTitle: h.removed ? '' : h.podcastTitle,
            imageUrl: Value(h.removed ? '' : h.imageUrl),
            enclosureUrl: h.removed ? '' : h.enclosureUrl,
            durationMs: Value(h.removed ? 0 : max(0, h.durationMs)),
            publishedAt: Value(
              publishedAt == null || h.removed ? null : _time(publishedAt),
            ),
            removed: Value(h.removed),
            updatedAt: _time(h.updatedAt),
            deviceId: h.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Never queued: a pulled item is already on the server.
  Future<MergeOutcome> _applyArchive(
    SyncEpisodeArchive a,
    bool Function(String, String, String) adopt,
  ) async {
    final feedUrl = _normalizedFeed(a.feedUrl);
    if (feedUrl == null || !_validGuid(feedUrl, a.guid)) {
      return MergeOutcome.skipped;
    }
    final local =
        await (_db.select(_db.episodeArchive)
              ..where((r) => r.feedUrl.equals(feedUrl) & r.guid.equals(a.guid)))
            .getSingleOrNull();
    if (!_wins(
      adopt(
        SyncKind.episodeArchive,
        episodeStateKey(feedUrl, a.guid),
        a.deviceId,
      ),
      a.updatedAt,
      a.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.episodeArchive)
        .insertOnConflictUpdate(
          EpisodeArchiveCompanion.insert(
            feedUrl: feedUrl,
            guid: a.guid,
            archived: Value(a.archived),
            updatedAt: _time(a.updatedAt),
            deviceId: a.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Never queued: a pulled item is already on the server. A definition key
  /// this build does not know (a newer app added it) is ignored; an item whose
  /// values are outside the limits is ignored whole.
  Future<MergeOutcome> _applySmartList(
    SyncSmartList l,
    bool Function(String, String, String) adopt,
    bool replay,
  ) async {
    final colour = SmartListColour.fromToken(l.colour.value);
    final definition = SmartListDefinition.fromJson(l.definition.toJson());
    if (colour == null || definition == null) return MergeOutcome.skipped;
    final list = SmartList(
      id: l.id,
      name: l.name,
      colour: colour,
      definition: definition,
      removed: l.removed,
    );
    if (list.issues.isNotEmpty ||
        l.deviceId.isEmpty ||
        l.deviceId.runes.length > 64 ||
        _forbidden.hasMatch(l.deviceId)) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.smartLists,
    )..where((r) => r.id.equals(l.id))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.smartList, l.id, l.deviceId),
      l.updatedAt,
      l.deviceId,
      local?.updatedAt,
      local?.deviceId,
      replay: replay,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.smartLists)
        .insertOnConflictUpdate(
          SmartListsCompanion.insert(
            id: l.id,
            name: l.name,
            colour: colour.name,
            definitionJson: jsonEncode(definition.toJson()),
            removed: Value(l.removed),
            updatedAt: _time(l.updatedAt),
            deviceId: l.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Never queued: a pulled item is already on the server. An item whose
  /// values are outside the limits is ignored whole.
  Future<MergeOutcome> _applyBookmark(
    SyncBookmark k,
    bool Function(String, String, String) adopt,
  ) async {
    // The feed URL is stored the way every per-episode kind stores it. No
    // device id check: the server already enforced its rule, and the other
    // kinds do not repeat it on pull.
    final feedUrl = _normalizedFeed(k.feedUrl);
    if (feedUrl == null ||
        guidHasUserInfo(k.guid) ||
        (bookmarkIssues(
          id: k.id,
          feedUrl: feedUrl,
          guid: k.guid,
          positionMs: k.positionMs,
          note: k.note,
        )..remove(BookmarkIssue.feedUrl)).isNotEmpty ||
        k.updatedAt < 0 ||
        k.createdAt < 0) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.bookmarks,
    )..where((r) => r.id.equals(k.id))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.bookmark, k.id, k.deviceId),
      k.updatedAt,
      k.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.bookmarks)
        .insertOnConflictUpdate(
          BookmarksCompanion.insert(
            id: k.id,
            feedUrl: feedUrl,
            guid: k.guid,
            positionMs: k.positionMs,
            note: Value(k.note),
            createdAt: _time(k.createdAt),
            removed: Value(k.removed),
            updatedAt: _time(k.updatedAt),
            deviceId: k.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Never queued: a pulled item is already on the server. An item whose
  /// values are outside the limits, or whose id is not the hash of its feed
  /// and GUID, is ignored whole. A live item whose bytes this device does not
  /// hold waits in the download queue (`downloaded` false); a tombstone's file
  /// is deleted after the page is committed ([_deleteRemovedTranscripts]).
  Future<MergeOutcome> _applyGeneratedTranscript(
    SyncGeneratedTranscript g,
    bool Function(String, String, String) adopt,
    _Effects effects,
  ) async {
    final feedUrl = _normalizedFeed(g.feedUrl);
    if (feedUrl == null ||
        !_transcriptValues(
          id: g.id,
          feedUrl: feedUrl,
          guid: g.guid,
          size: g.size,
          sha256: g.sha256,
        ) ||
        g.updatedAt < 0 ||
        g.createdAt < 0) {
      return MergeOutcome.skipped;
    }
    final local = await _transcriptRow(g.id);
    if (!_wins(
      adopt(SyncKind.generatedTranscript, g.id, g.deviceId),
      g.updatedAt,
      g.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    // The very bytes this device holds stay downloaded.
    final same =
        local != null &&
        !local.removed &&
        local.downloaded &&
        local.sha256 == g.sha256;
    await _db
        .into(_db.generatedTranscripts)
        .insertOnConflictUpdate(
          GeneratedTranscriptsCompanion.insert(
            id: g.id,
            feedUrl: feedUrl,
            guid: g.guid,
            language: Value(g.language),
            model: Value(g.model),
            size: g.size,
            sha256: g.sha256,
            createdAt: _time(g.createdAt),
            removed: Value(g.removed),
            updatedAt: _time(g.updatedAt),
            deviceId: g.deviceId,
            originDeviceId: Value(
              local != null && (same || g.removed)
                  ? local.originDeviceId
                  : g.deviceId,
            ),
            originPlatform: Value(
              local != null && (same || g.removed)
                  ? local.originPlatform
                  : g.platform?.value,
            ),
            downloaded: Value(!g.removed && same),
          ),
        );
    if (g.removed) {
      effects.removedTranscripts.add((Uri.parse(feedUrl), g.guid));
      // A deleted transcript frees quota: uploads are tried again.
      await _db.clearTranscriptQuotaFull();
    }
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Deletes the files of the tombstones a page applied, unless the episode
  /// has a live transcript again since.
  Future<void> _deleteRemovedTranscripts(List<(Uri, String)> removed) async {
    final files = _generatedFiles;
    if (files == null) return;
    for (final (feedUrl, guid) in removed) {
      try {
        final row = await _transcriptRow(generatedTranscriptId(feedUrl, guid));
        if (row != null && row.removed) await files.delete(feedUrl, guid);
      } catch (_) {
        // The tombstone is stored; the file is a leftover.
      }
    }
  }

  // --- generated transcript blobs -----------------------------------------------

  /// Whether a live transcript this device holds waits in the outbox for its
  /// blob to go up.
  Future<bool> _hasBlobsToUpload() async {
    if (_transcripts == null || _generatedFiles == null) return false;
    final queued = await (_db.select(
      _db.syncOutbox,
    )..where((o) => o.kind.equals(SyncKind.generatedTranscript))).get();
    for (final q in queued) {
      final row = await _transcriptRow(q.itemKey);
      if (row != null && !row.removed && row.downloaded) return true;
    }
    return false;
  }

  /// Uploads the blob of every live transcript queued in the outbox, before
  /// the metadata that announces it is sent. Returns, by id, the SHA-256 of
  /// each blob that went up: a live item is sent only with that hash, so the
  /// others wait for the next run (a failure that can pass, the quota, or a
  /// regeneration while the bytes were going up). A transcript
  /// the server refuses for its size, or whose file is gone or changed, is
  /// dropped from the outbox and stays on this device. Nothing but counts is
  /// logged.
  Future<Map<String, String>> _uploadBlobs(String accessToken) async {
    final queued =
        await (_db.select(_db.syncOutbox)
              ..where((o) => o.kind.equals(SyncKind.generatedTranscript))
              ..orderBy([(o) => OrderingTerm.asc(o.enqueuedAt)]))
            .get();
    if (queued.isEmpty) return {};
    final transport = _transcripts;
    final files = _generatedFiles;
    if (transport == null || files == null) return {};
    final uploaded = <String, String>{};
    final dropped = <_Sent>[];
    var stopped = await _db.transcriptQuotaFull();
    for (final q in queued) {
      final row = await _transcriptRow(q.itemKey);
      // Tombstones carry no blob; a row that cannot be sent is dropped by the
      // plan.
      if (row == null ||
          row.removed ||
          !row.downloaded ||
          _generatedTranscriptOf(row) == null) {
        continue;
      }
      if (stopped) continue;
      final vtt = await files.read(Uri.parse(row.feedUrl), row.guid);
      if (vtt == null || transcriptSha256(vtt) != row.sha256) {
        dropped.add(_Sent(q));
        continue;
      }
      try {
        await transport.putTranscript(
          accessToken,
          row.id,
          row.sha256,
          Uint8List.fromList(gzip.encode(vtt)),
        );
        uploaded[row.id] = row.sha256;
      } on SyncException catch (e) {
        switch (e.kind) {
          case SyncFailureKind.quotaExceeded:
            await _write(_db.setTranscriptQuotaFull);
            stopped = true;
          case SyncFailureKind.payloadTooLarge:
          case SyncFailureKind.invalidRequest:
            dropped.add(_Sent(q));
            debugPrint('sync: a transcript was refused (${e.kind.name})');
          case SyncFailureKind.unauthorized:
          case SyncFailureKind.notSignedIn:
          case SyncFailureKind.sessionChanged:
            rethrow;
          case SyncFailureKind.unavailable:
            // The server has no blob storage: wait, nothing to retry soon.
            stopped = true;
          default:
            stopped = true;
            _transcriptFailure ??= e;
        }
      }
    }
    if (dropped.isNotEmpty) {
      await _clearSent(dropped);
      debugPrint('sync: dropped ${dropped.length} generated_transcript');
    }
    return uploaded;
  }

  /// Fetches, one at a time, the transcripts other devices generated that
  /// this device does not hold (`downloaded` false, so the queue survives a
  /// restart), after the run, never failing it. Whatever stays is tried by
  /// the next run.
  void _startDownloads(String accessToken) {
    if (_transcripts == null || _generatedFiles == null) return;
    _downloads = _downloads.then((_) async {
      try {
        await _drainDownloads(accessToken);
      } catch (_) {
        // Tried again by the next run.
      }
    });
  }

  Future<void> _drainDownloads(String accessToken) async {
    final pending =
        await (_db.select(_db.generatedTranscripts)
              ..where(
                (t) => t.removed.equals(false) & t.downloaded.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
            .get();
    for (final queued in pending) {
      final row = await _transcriptRow(queued.id);
      if (row == null ||
          row.removed ||
          row.downloaded ||
          row.sha256 != queued.sha256) {
        continue;
      }
      if (!await _downloadOne(accessToken, row)) return;
    }
  }

  /// Gets the transcript of [row] and keeps it when its SHA-256 is the one
  /// the item announced. False to stop the queue (the session or the
  /// connection failed: the next ones would too).
  Future<bool> _downloadOne(
    String accessToken,
    GeneratedTranscriptRow row,
  ) async {
    final files = _generatedFiles!;
    final feedUrl = Uri.parse(row.feedUrl);
    try {
      final local = await files.read(feedUrl, row.guid);
      if (local != null && transcriptSha256(local) == row.sha256) {
        await _markDownloaded(row);
        return true;
      }
      final blob = await _transcripts!.getTranscript(accessToken, row.id);
      final vtt = await _inflate(blob.gzipped);
      if (vtt == null ||
          transcriptSha256(vtt) != row.sha256 ||
          (blob.sha256 != null && blob.sha256 != row.sha256)) {
        debugPrint('sync: a downloaded transcript did not match its hash');
        return true;
      }
      await _keepBytes(row, vtt);
      return true;
    } on SyncException catch (e) {
      // No blob (yet) is that transcript's problem only.
      return e.kind == SyncFailureKind.notFound;
    }
  }

  /// Keeps [vtt], the bytes [row] announces, and marks the row downloaded.
  /// Written only if the row still expects these bytes at the moment of the
  /// write, inside the episode's section: a local regeneration or deletion
  /// made meanwhile is never overwritten. False when nothing was kept.
  Future<bool> _keepBytes(GeneratedTranscriptRow row, Uint8List vtt) async {
    final files = _generatedFiles!;
    final feedUrl = Uri.parse(row.feedUrl);
    if (!await files.writeDownloaded(
      feedUrl,
      row.guid,
      vtt,
      stillExpected: () async {
        final current = await _transcriptRow(row.id);
        return current != null &&
            !current.removed &&
            current.sha256 == row.sha256;
      },
      language: row.language,
      model: row.model,
    )) {
      return false;
    }
    final after = await _transcriptRow(row.id);
    if (after == null || after.removed) {
      await files.delete(feedUrl, row.guid);
      return false;
    }
    if (after.sha256 == row.sha256) await _markDownloaded(row);
    return true;
  }

  Future<void> _markDownloaded(GeneratedTranscriptRow row) =>
      (_db.update(_db.generatedTranscripts)..where(
            (t) =>
                t.id.equals(row.id) &
                t.sha256.equals(row.sha256) &
                t.removed.equals(false),
          ))
          .write(const GeneratedTranscriptsCompanion(downloaded: Value(true)));

  /// The text of a gzip body, null when it is not gzip or inflates past the
  /// transcript cap (a gzip bomb is never inflated whole).
  static Future<Uint8List?> _inflate(Uint8List gzipped) async {
    try {
      final out = BytesBuilder(copy: false);
      await for (final chunk in gzip.decoder.bind(Stream.value(gzipped))) {
        out.add(chunk);
        if (out.length > transcriptMaxBytes) return null;
      }
      return out.takeBytes();
    } catch (_) {
      return null;
    }
  }

  /// Never queued: a pulled item is already on the server. An item whose
  /// values are outside the limits (or whose colour or icon this build does
  /// not know) is ignored whole.
  Future<MergeOutcome> _applyFolder(
    SyncFolder f,
    bool Function(String, String, String) adopt,
  ) async {
    final colour = SmartListColour.fromToken(f.colour.value);
    final icon = FolderIcon.fromToken(f.icon.value);
    if (colour == null || icon == null) return MergeOutcome.skipped;
    final folder = Folder(
      id: f.id,
      name: f.name,
      colour: colour,
      icon: icon,
      position: f.position,
      removed: f.removed,
    );
    if (folder.issues.isNotEmpty ||
        !_deviceIdValid(f.deviceId) ||
        f.updatedAt < 0) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.folders,
    )..where((r) => r.id.equals(f.id))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.folder, f.id, f.deviceId),
      f.updatedAt,
      f.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.folders)
        .insertOnConflictUpdate(
          FoldersCompanion.insert(
            id: f.id,
            name: f.name,
            colour: colour.name,
            icon: icon.name,
            position: f.position,
            removed: Value(f.removed),
            updatedAt: _time(f.updatedAt),
            deviceId: f.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Never queued: a pulled item is already on the server. The folder is not
  /// looked up: a membership naming a folder not received yet (or deleted)
  /// is stored and reads as loose until the folder arrives.
  Future<MergeOutcome> _applyPodcastFolder(
    SyncPodcastFolder m,
    bool Function(String, String, String) adopt,
  ) async {
    final feedUrl = _normalizedFeed(m.feedUrl);
    final folderId = m.folderId;
    if (feedUrl == null ||
        (folderId != null && !isCanonicalUuid(folderId)) ||
        !_deviceIdValid(m.deviceId) ||
        m.updatedAt < 0) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.podcastFolders,
    )..where((r) => r.feedUrl.equals(feedUrl))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.podcastFolder, feedUrl, m.deviceId),
      m.updatedAt,
      m.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.podcastFolders)
        .insertOnConflictUpdate(
          PodcastFoldersCompanion.insert(
            feedUrl: feedUrl,
            folderId: Value(folderId),
            updatedAt: _time(m.updatedAt),
            deviceId: m.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  Future<MergeOutcome> _applyEpisodeSort(
    SyncEpisodeSort e,
    bool Function(String, String, String) adopt,
  ) async {
    final feedUrl = _normalizedFeed(e.feedUrl);
    if (feedUrl == null || !_deviceIdValid(e.deviceId) || e.updatedAt < 0) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.podcastEpisodeSorts,
    )..where((r) => r.feedUrl.equals(feedUrl))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.episodeSort, feedUrl, e.deviceId),
      e.updatedAt,
      e.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.podcastEpisodeSorts)
        .insertOnConflictUpdate(
          PodcastEpisodeSortsCompanion.insert(
            feedUrl: feedUrl,
            sort: Value(e.sort?.name),
            updatedAt: _time(e.updatedAt),
            deviceId: e.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// Never queued: a pulled item is already on the server. An item whose
  /// values are outside the limits is ignored whole.
  Future<MergeOutcome> _applyRadioFavourite(
    SyncRadioFavourite f,
    bool Function(String, String, String) adopt,
  ) async {
    final station = FavouriteStation(
      id: f.stationId,
      name: f.name,
      streamUrl: f.streamUrl,
      favicon: f.favicon,
      countryCode: f.countryCode,
      languages: f.languages,
      hls: f.hls,
      position: f.position,
    );
    if (station.issues.isNotEmpty ||
        !_deviceIdValid(f.deviceId) ||
        f.updatedAt < 0) {
      return MergeOutcome.skipped;
    }
    final local = await (_db.select(
      _db.radioFavourites,
    )..where((r) => r.stationId.equals(f.stationId))).getSingleOrNull();
    if (!_wins(
      adopt(SyncKind.radioFavourite, f.stationId, f.deviceId),
      f.updatedAt,
      f.deviceId,
      local?.updatedAt,
      local?.deviceId,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.radioFavourites)
        .insertOnConflictUpdate(
          RadioFavouritesCompanion.insert(
            stationId: f.stationId,
            name: f.name,
            streamUrl: f.streamUrl,
            favicon: Value(f.favicon),
            countryCode: Value(f.countryCode),
            languages: Value(
              DriftRadioFavouritesRepository.encodeLanguages(f.languages),
            ),
            hls: Value(f.hls),
            position: f.position,
            removed: Value(f.removed),
            updatedAt: _time(f.updatedAt),
            deviceId: f.deviceId,
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  /// A counters row of any device. Only the owning device writes a row, so
  /// the stamp rule decides between the copies of one row; a row of another
  /// device is never edited here, only replaced by a newer copy of itself.
  Future<MergeOutcome> _applyStat(
    SyncListeningStat r,
    bool Function(String, String, String) adopt,
    bool replay,
  ) async {
    final feedUrl = _normalizedFeed(r.feedUrl);
    if (feedUrl == null ||
        !_validStat(
          r.day,
          feedUrl,
          r.deviceId,
          r.listenedMs,
          r.speedSavedMs,
          r.skipSavedMs,
          r.trimSavedMs,
        )) {
      return MergeOutcome.skipped;
    }
    final local =
        await (_db.select(_db.listeningStats)..where(
              (x) =>
                  x.day.equals(r.day) &
                  x.feedUrl.equals(feedUrl) &
                  x.deviceId.equals(r.deviceId),
            ))
            .getSingleOrNull();
    if (!_wins(
      adopt(
        SyncKind.listeningStats,
        statsKey(r.day, feedUrl, r.deviceId),
        r.deviceId,
      ),
      r.updatedAt,
      r.deviceId,
      local?.updatedAt,
      local?.deviceId,
      replay: replay,
    )) {
      return MergeOutcome.skipped;
    }
    await _db
        .into(_db.listeningStats)
        .insertOnConflictUpdate(
          ListeningStatsCompanion.insert(
            day: r.day,
            feedUrl: feedUrl,
            deviceId: r.deviceId,
            listenedMs: Value(r.listenedMs),
            speedSavedMs: Value(r.speedSavedMs),
            skipSavedMs: Value(r.skipSavedMs),
            trimSavedMs: Value(r.trimSavedMs),
            updatedAt: _time(r.updatedAt),
          ),
        );
    return local == null ? MergeOutcome.added : MergeOutcome.updated;
  }

  // --- background fetches -------------------------------------------------------

  void _startFetches() {
    final refresh = _refreshFeed;
    final feeds = _toFetch.toList();
    _toFetch.clear();
    if (refresh == null || feeds.isEmpty) return;
    _fetches = _fetches.then((_) async {
      var next = 0;
      Future<void> worker() async {
        while (next < feeds.length) {
          final feed = feeds[next++];
          try {
            await refresh(Uri.parse(feed));
          } catch (_) {
            // Offline or a host problem: the row shows with its title and the
            // next refresh fills in the episodes.
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < min(_concurrentFetches, feeds.length); i++)
          worker(),
      ]);
    });
  }
}

/// An outbox row as it was read: what was sent, so exactly that is removed.
class _Sent {
  _Sent(SyncOutboxRow row)
    : kind = row.kind,
      itemKey = row.itemKey,
      enqueuedAt = row.enqueuedAt;

  final String kind;
  final String itemKey;
  final int enqueuedAt;
}

class _Built extends _Sent {
  _Built(super.row, this.item) : bytes = _size(item);

  final Object item;
  final int bytes;

  static int _size(Object item) {
    final json = switch (item) {
      final SyncSubscription s => s.toJson(),
      final SyncEpisodeState s => s.toJson(),
      final SyncQueue q => q.toJson(),
      final SyncSetting s => s.toJson(),
      final SyncPodcastSettings s => s.toJson(),
      final SyncHistory h => h.toJson(),
      final SyncListeningStat r => r.toJson(),
      final SyncEpisodeArchive a => a.toJson(),
      final SyncSmartList l => l.toJson(),
      final SyncBookmark k => k.toJson(),
      final SyncFolder f => f.toJson(),
      final SyncPodcastFolder m => m.toJson(),
      final SyncEpisodeSort e => e.toJson(),
      final SyncRadioFavourite r => r.toJson(),
      final SyncGeneratedTranscript g => g.toJson(),
      _ => const <String, Object?>{},
    };
    return utf8.encode(jsonEncode(json)).length;
  }
}

class _Chunk {
  final subscriptions = <SyncSubscription>[];
  final episodeStates = <SyncEpisodeState>[];
  SyncQueue? queue;

  /// The entries of [queue], to forget as retained once it is acknowledged.
  Set<(String, String)> queueKeys = const {};
  final settings = <SyncSetting>[];
  final podcastSettings = <SyncPodcastSettings>[];
  final history = <SyncHistory>[];
  final listeningStats = <SyncListeningStat>[];
  final episodeArchive = <SyncEpisodeArchive>[];
  final smartLists = <SyncSmartList>[];
  final bookmarks = <SyncBookmark>[];
  final folders = <SyncFolder>[];
  final podcastFolders = <SyncPodcastFolder>[];
  final episodeSorts = <SyncEpisodeSort>[];
  final radioFavourites = <SyncRadioFavourite>[];
  final generatedTranscripts = <SyncGeneratedTranscript>[];
  final rows = <_Sent>[];

  /// What was sent: kind and key to the generation of the row.
  final generations = <String, int>{};
  int count = 0;
  int bytes = 0;

  void add(_Built built) {
    switch (built.item) {
      case final SyncSubscription s:
        subscriptions.add(s);
      case final SyncEpisodeState s:
        episodeStates.add(s);
      case final SyncQueue q:
        queue = q;
        queueKeys = {for (final e in q.items) (e.feedUrl, e.guid)};
      case final SyncSetting s:
        settings.add(s);
      case final SyncPodcastSettings s:
        podcastSettings.add(s);
      case final SyncHistory h:
        history.add(h);
      case final SyncListeningStat r:
        listeningStats.add(r);
      case final SyncEpisodeArchive a:
        episodeArchive.add(a);
      case final SyncSmartList l:
        smartLists.add(l);
      case final SyncBookmark k:
        bookmarks.add(k);
      case final SyncFolder f:
        folders.add(f);
      case final SyncPodcastFolder m:
        podcastFolders.add(m);
      case final SyncEpisodeSort e:
        episodeSorts.add(e);
      case final SyncRadioFavourite r:
        radioFavourites.add(r);
      case final SyncGeneratedTranscript g:
        generatedTranscripts.add(g);
    }
    rows.add(built);
    generations[SyncEngine._sentKey(built.kind, built.itemKey)] =
        built.enqueuedAt;
    count++;
    bytes += built.bytes;
  }

  SyncChanges? get changes => count == 0
      ? null
      : SyncChanges(
          subscriptions: subscriptions,
          episodeStates: episodeStates,
          queue: queue,
          settings: settings,
          podcastSettings: podcastSettings,
          history: history,
          listeningStats: listeningStats,
          episodeArchive: episodeArchive,
          smartList: smartLists,
          bookmark: bookmarks,
          folder: folders,
          podcastFolder: podcastFolders,
          episodeSort: episodeSorts,
          radioFavourite: radioFavourites,
          generatedTranscript: generatedTranscripts,
        );
}

/// What a page asks for after it was committed.
class _Effects {
  final fetch = <String>{};

  /// Feed to the revision its tombstone was written as.
  final unsubscribed = <String, int>{};

  /// The generated transcripts whose tombstone a page applied.
  final removedTranscripts = <(Uri, String)>[];
}

/// The transport of [SyncEngine.merging]: there is no server.
class _NoTransport implements SyncTransport {
  const _NoTransport();

  @override
  Future<SyncResponse> sync(String accessToken, SyncRequest request) =>
      throw const SyncException(SyncFailureKind.notSignedIn);
}
