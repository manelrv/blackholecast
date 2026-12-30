import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;

import '../../domain/credential_store.dart';
import '../../domain/download_manager.dart';
import '../../domain/feed_refresh.dart';
import '../../domain/new_episode.dart' show newEpisodeWindow;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../feed/feed_fetcher.dart';
import 'app_database.dart';
import 'drift_discovery_repository.dart';
import 'drift_queue_repository.dart' show DriftQueueRepository;
import 'episode_search_index.dart';
import 'row_mapping.dart';
import 'sync_keys.dart';

/// Subscriptions on the device database.
///
/// Unsubscribing sets the `removed` tombstone and keeps the row, its episodes
/// and the episode states. Tokens in the feed URL stay in the database; a
/// username and password go to the [CredentialStore] (the platform keychain)
/// once a fetch proved them good (S13).
///
/// With [downloads], unsubscribing also deletes the podcast's downloads (S7).
class DriftPodcastRepository implements PodcastRepository {
  DriftPodcastRepository(
    this._db,
    this._fetcher, {
    DateTime Function()? clock,
    this._downloads,
    this._credentialStore,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final FeedFetcher _fetcher;
  final DateTime Function() _clock;
  final DownloadManager? _downloads;
  final CredentialStore? _credentialStore;

  /// Tail of the lock chain of each feed key; see [_locked].
  final _tails = <String, Future<void>>{};

  /// Feed keys with an explicit sign-in running; see [refresh].
  /// Sign-ins in progress per feed key (several can overlap); an automatic
  /// refresh of a feed in this map is skipped instead of waiting for the lock.
  final _signingIn = <String, int>{};

  /// Feeds fetched at once by [refreshAll].
  static const _maxConcurrentRefreshes = 4;

  /// Stored in `refresh_error` (no schema change) when an automatic refresh
  /// skipped a feed because its saved login cannot be read; not a
  /// [FeedFetchErrorKind], since no fetch happened.
  static const _loginUnreadableMarker = 'loginUnreadable';

  /// The episodes of each feed as the open [watchSubscriptions] listeners read
  /// them, with the signature they were read at. One copy for all listeners (a
  /// big library has tens of thousands of episodes: a copy per listener, and
  /// one more per `.first`, was most of the memory of a refresh); emptied when
  /// the last listener leaves.
  final _episodeCache = <String, _FeedEpisodes>{};
  var _watchers = 0;

  /// Episode reads that are running, per feed, with the signature they are
  /// for (see [_withEpisodes]).
  final _reading = <String, _PendingRead>{};

  @override
  Stream<List<Podcast>> watchSubscriptions() {
    // Re-read on a change of `podcasts` or of `episodes`: an episode row that
    // appears alone (S11: a download restores the row a refresh dropped) must
    // reach open listeners too. Each listener has its own state (see
    // [_SubscriptionsWatch]); the episode lists are shared (see
    // [_episodeCache]).
    return Stream.multi(isBroadcast: true, (controller) {
      final watch = _SubscriptionsWatch(this, controller);
      _watchers++;
      controller.onCancel = () {
        if (--_watchers == 0) _episodeCache.clear();
        return watch.close();
      };
      watch.start();
    });
  }

  @override
  Stream<List<Podcast>> watchHomePodcasts() {
    return Stream.multi(isBroadcast: true, (controller) {
      final watch = _SubscriptionsWatch(this, controller, home: true);
      controller.onCancel = watch.close;
      watch.start();
    });
  }

  /// The episodes [watchHomePodcasts] carries, by feed URL, in feed order:
  /// published after [since], or started and not finished (position above
  /// zero, not played: a superset of the continue-listening list and of what
  /// the new-episode rule can need). No index: the scan is cheap next to
  /// building every episode.
  Future<Map<String, List<Episode>>> _homeEpisodes(DateTime since) async {
    final result = await _db
        .customSelect(
          'SELECT e.* FROM episodes e WHERE e.published_at >= ?1 OR EXISTS ('
          'SELECT 1 FROM episode_states s WHERE s.feed_url = e.feed_url '
          'AND s.guid = e.guid AND s.position_ms > 0 AND s.played = 0) '
          'ORDER BY e.feed_index',
          variables: [Variable<DateTime>(since)],
          readsFrom: {_db.episodes, _db.episodeStates},
        )
        .get();
    final byFeed = <String, List<Episode>>{};
    for (final r in result) {
      final row = _db.episodes.map(r.data);
      (byFeed[row.feedUrl] ??= []).add(episodeFromRow(row));
    }
    return byFeed;
  }

  List<PodcastRow> _byTitle(List<PodcastRow> rows) => [...rows]
    ..sort((a, b) {
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle != 0 ? byTitle : a.feedUrl.compareTo(b.feedUrl);
    });

  /// The signature of the episodes of each of [rows], by feed URL.
  ///
  /// `revision:count:max(rowid)`: the podcast row's `revision` plus an
  /// aggregate over the feed's episode rows. Every write path changes it: the
  /// store transaction (subscribe, refresh) deletes the feed's rows, inserts
  /// new ones and bumps `revision` in the same transaction; the download
  /// manager inserts one row, which changes the count and takes a rowid above
  /// every existing one. Nothing updates an episode row in place. The body
  /// hash is there because a rewrite of a feed can reuse the same row ids once
  /// its rows were the highest, and every rewrite stores the hash of the body
  /// it read; `revision` stands in for a row without one. Unlike `revision`,
  /// the hash stays put when a refresh finds the feed unchanged or fails. A
  /// rewrite of the same body is "Load more" (a new cap) or a subscribe,
  /// which stamps `updated_at` (and may decode the same bytes differently),
  /// so both complete the signature. A feed with no episode rows has nothing
  /// to rewrite: without a hash it skips the revision too, so a feed that came
  /// by sync and keeps failing does not wake every listener.
  Future<Map<String, String>> _signatures(List<PodcastRow> rows) async {
    if (rows.isEmpty) return const {};
    final marks = List.filled(rows.length, '?').join(',');
    final result = await _db
        .customSelect(
          'SELECT feed_url, COUNT(*) AS n, MAX(rowid) AS top FROM episodes '
          'WHERE feed_url IN ($marks) GROUP BY feed_url',
          variables: [for (final r in rows) Variable<String>(r.feedUrl)],
        )
        .get();
    final stats = {
      for (final r in result)
        r.read<String>('feed_url'): '${r.read<int>('n')}:${r.read<int>('top')}',
    };
    return {
      for (final r in rows)
        r.feedUrl: [
          r.bodyHash ??
              (stats.containsKey(r.feedUrl) ? 'r${r.revision}' : 'none'),
          r.episodeCap,
          r.updatedAt.microsecondsSinceEpoch,
          stats[r.feedUrl] ?? '0:0',
        ].join(':'),
    };
  }

  /// Most episode rows one query of [_readEpisodes] returns (a feed with more
  /// is read alone).
  static const _readBatchRows = 3000;

  /// Reads the episodes of [feeds] in batches of about [_readBatchRows] rows,
  /// one after the other. The database has one connection and runs a query to
  /// its end before the next: one query for every episode of a big library
  /// held it for seconds on a phone, and everything else (Home's own query,
  /// the episode states, a play action) waited behind it. Between batches
  /// those take their turn. A feed is never split, so each list is read at one
  /// moment.
  Future<Map<String, List<Episode>>> _readEpisodes(List<String> feeds) async {
    final counts = <String, int>{};
    for (final r
        in await _db
            .customSelect(
              'SELECT feed_url, COUNT(*) AS n FROM episodes GROUP BY feed_url',
              readsFrom: {_db.episodes},
            )
            .get()) {
      counts[r.read<String>('feed_url')] = r.read<int>('n');
    }
    final batches = <List<String>>[];
    var current = <String>[];
    var rowsInBatch = 0;
    for (final feed in feeds) {
      final n = counts[feed] ?? 0;
      if (current.isNotEmpty && rowsInBatch + n > _readBatchRows) {
        batches.add(current);
        current = [];
        rowsInBatch = 0;
      }
      current.add(feed);
      rowsInBatch += n;
    }
    if (current.isNotEmpty) batches.add(current);

    final byFeed = <String, List<Episode>>{for (final f in feeds) f: []};
    for (final batch in batches) {
      final rows =
          await (_db.select(_db.episodes)
                ..where((e) => e.feedUrl.isIn(batch))
                ..orderBy([(e) => OrderingTerm.asc(e.feedIndex)]))
              .get();
      for (final e in rows) {
        byFeed[e.feedUrl]!.add(episodeFromRow(e));
      }
    }
    return byFeed;
  }

  /// The podcasts with their episodes. [_episodeCache] holds, per feed, the
  /// episodes of the last call and the signature they were read at; a feed
  /// with the same signature reuses that list, and feeds no longer in [rows]
  /// are dropped. Nothing is cached once no listener is open.
  ///
  /// A feed's list comes only from the read started for that feed's own
  /// signature (see [_reading]), so an older batch that ends late never
  /// replaces or is cached under a newer signature. The signature is read
  /// before the episodes: a list can be newer than its signature (the next run
  /// reads it again), never older.
  Future<List<Podcast>> _withEpisodes(
    List<PodcastRow> rows,
    Map<String, String> signatures,
  ) async {
    final lists = <String, List<Episode>>{};
    final stale = <String>[];
    for (final r in rows) {
      final cached = _episodeCache[r.feedUrl];
      if (cached != null && cached.signature == signatures[r.feedUrl]) {
        lists[r.feedUrl] = cached.episodes;
      } else {
        stale.add(r.feedUrl);
      }
    }
    if (stale.isNotEmpty) {
      // A read already running for the same signature is shared, so listeners
      // that start together get the same Episode objects. Each feed takes its
      // list only from the read that was started for its own signature: a
      // batch can carry feeds of other signatures (read earlier), and those
      // must never be taken from it.
      final source = <String, Future<Map<String, List<Episode>>>>{};
      final missing = <String>[];
      for (final feed in stale) {
        final pending = _reading[feed];
        if (pending != null && pending.signature == signatures[feed]) {
          source[feed] = pending.read;
        } else {
          missing.add(feed);
        }
      }
      if (missing.isNotEmpty) {
        final read = _readEpisodes(missing);
        for (final feed in missing) {
          _reading[feed] = _PendingRead(signatures[feed]!, read);
          source[feed] = read;
        }
        unawaited(
          read.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
            for (final feed in missing) {
              if (identical(_reading[feed]?.read, read)) _reading.remove(feed);
            }
          }),
        );
      }
      final fresh = <String, List<Episode>>{};
      for (final feed in stale) {
        final read = await source[feed]!;
        fresh[feed] = read[feed] ?? const [];
      }
      for (final feed in stale) {
        lists[feed] = fresh[feed] ?? const [];
        if (_watchers > 0) {
          _episodeCache[feed] = _FeedEpisodes(signatures[feed]!, lists[feed]!);
        }
      }
    }
    _episodeCache.removeWhere((feed, _) => !signatures.containsKey(feed));
    return List.unmodifiable([
      for (final r in rows) podcastFromRow(r, lists[r.feedUrl]!),
    ]);
  }

  @override
  Future<Podcast> subscribe(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedUpdated? previewFeed,
  }) async {
    final key = normalizeFeedUrl(feedUrl).toString();
    // A podcast followed before keeps the cap its listener chose (D43).
    final before = await (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
    final cap = before?.episodeCap ?? defaultEpisodeCap;
    final canReuse =
        previewFeed != null &&
        cap == defaultEpisodeCap &&
        credentials == null &&
        feedUrl.userInfo.isEmpty &&
        normalizeFeedUrl(previewFeed.podcast.feedUrl).toString() == key;
    final result = canReuse
        ? previewFeed
        : await _fetcher.fetch(
            feedUrl,
            credentials: credentials,
            maxEpisodes: cap,
          );
    final updated = switch (result) {
      FeedUpdated() => result,
      // No validators are sent, so a 304 would be a server bug.
      FeedNotModified() => throw const FeedFetchException(
        FeedFetchErrorKind.httpStatus,
        'unexpected 304 without validators',
        statusCode: 304,
      ),
    };
    final deviceId = await _db.deviceId();
    return _locked(key, () async {
      final written = _Written();
      await _store(
        key,
        updated,
        _clock().toUtc(),
        deviceId: deviceId,
        written: written,
      );
      // S7: the fetch worked, so the login is good. Keep the explicit one,
      // else the one in the URL; with neither, an older stored login is
      // dropped. `uses_credentials` was set to false in the transaction above;
      // it becomes true only once the login is saved, and only if the row is
      // still the revision this subscribe wrote (another isolate may have
      // replaced the subscription while the keychain was busy).
      final login = credentials ?? credentialsFromUserInfo(feedUrl);
      if (login != null) {
        if (await _saveCredentials(key, login)) {
          await _setUsesCredentialsIf(key, written.revision!);
        }
      } else {
        await _deleteCredentials(key);
      }
      return updated.podcast;
    });
  }

  @override
  Future<List<Episode>> refresh(
    Uri feedUrl, {
    FeedCredentials? credentials,
  }) async {
    final key = normalizeFeedUrl(feedUrl).toString();
    if (credentials != null) return _signIn(key, credentials);
    return (await _refreshAuto(key, userInitiated: true)).episodes;
  }

  @override
  Future<void> loadMoreEpisodes(Uri feedUrl) async {
    final key = normalizeFeedUrl(feedUrl).toString();
    await _refreshAuto(key, userInitiated: true, raiseCap: true);
  }

  /// An automatic refresh. `attempted` is false when it was skipped: a
  /// sign-in running for this feed is itself a refresh of it (and holds the
  /// lock for its whole fetch), the podcast is not subscribed, or the keychain
  /// holds a login for it but cannot be read. In that last case no request is
  /// sent (it would be refused and would prompt for a password that is still
  /// stored). [refreshAll] skips silently; a [userInitiated] single-feed
  /// refresh (the user is looking at it, the phone is unlocked) records
  /// `unauthorized`, so the Sign in notice appears and a sign-in overwrites the
  /// unreadable entry, and throws an `unauthorized` [FeedFetchException].
  ///
  /// With [raiseCap] (see [loadMoreEpisodes]) the fetch is a full read with a
  /// cap [episodeCapStep] higher, and it returns no new episodes.
  Future<({List<Episode> episodes, bool attempted})> _refreshAuto(
    String key, {
    required bool userInitiated,
    bool raiseCap = false,
  }) async {
    const skipped = (episodes: <Episode>[], attempted: false);
    if (_signingIn.containsKey(key)) return skipped;
    // The snapshot (revision, validators, stored login) is read under the
    // same lock as the subscribe / unsubscribe that change them, then the
    // lock is released for the network.
    var unreadable = false;
    int? unreadableRevision;
    final start = await _locked(key, () async {
      // The revision before the keychain read: another isolate can replace
      // the subscription while the read is pending, and a stale failure must
      // not mark the replacement unauthorized.
      final before = (await _activeRow(key))?.revision;
      try {
        return await _snapshot(key, null);
      } on CredentialStoreUnavailable {
        unreadable = true;
        unreadableRevision = before;
        if (userInitiated && !raiseCap && before != null) {
          await _restoreUnauthorized(key, before);
        }
        return null;
      }
    });
    if (unreadable) {
      if (userInitiated) {
        throw const FeedFetchException(
          FeedFetchErrorKind.unauthorized,
          'the saved login could not be read; sign in again',
        );
      }
      await _recordLoginUnreadable(key, unreadableRevision);
      return skipped;
    }
    if (start == null) return skipped;
    // Null: the row changed meanwhile and nothing was written.
    final fresh = await _refreshFrom(
      key,
      start,
      locked: false,
      raiseCap: raiseCap,
    );
    return (episodes: fresh ?? const <Episode>[], attempted: true);
  }

  /// A refresh with a login the user just typed (the sign-in dialog). Holds
  /// the feed lock for the whole operation, fetch included (rare, user
  /// initiated), so nothing in this process interleaves. If the row still
  /// changed (another isolate), it retries once from a fresh snapshot; a
  /// podcast that is missing or unsubscribed throws
  /// [PodcastNotSubscribedException]. Succeeds only when a fresh 200 parsed
  /// and the login was saved.
  Future<List<Episode>> _signIn(String key, FeedCredentials login) async {
    _signingIn.update(key, (n) => n + 1, ifAbsent: () => 1);
    try {
      return await _locked(key, () async {
        for (var attempt = 0; attempt < 2; attempt++) {
          final start = await _snapshot(key, login);
          if (start == null) throw const PodcastNotSubscribedException();
          final fresh = await _refreshFrom(key, start, locked: true);
          if (fresh != null) return fresh;
        }
        throw const FeedFetchException(
          FeedFetchErrorKind.network,
          'the subscription changed while signing in; try again',
        );
      });
    } finally {
      final left = _signingIn[key]! - 1;
      if (left == 0) {
        _signingIn.remove(key);
      } else {
        _signingIn[key] = left;
      }
    }
  }

  /// The row and the login to refresh with: [explicit] when given, else the
  /// stored one (read only when the row says it has one). Null when the
  /// podcast is not subscribed. Throws [CredentialStoreUnavailable] when the
  /// stored login cannot be read. Call it under the feed lock.
  Future<_Start?> _snapshot(String key, FeedCredentials? explicit) async {
    final row = await _activeRow(key);
    if (row == null) return null;
    return _Start(
      row,
      explicit ?? (row.usesCredentials ? await _readCredentials(key) : null),
      explicit: explicit != null,
    );
  }

  /// Fetches from [start] and writes the result if the row is still the
  /// revision [start] was taken at; returns the new episodes, or null when it
  /// is not (nothing written). [locked]: the caller already holds the feed
  /// lock. [raiseCap]: read the whole feed again with the podcast's cap raised
  /// by [episodeCapStep], and store that cap.
  Future<List<Episode>?> _refreshFrom(
    String key,
    _Start start, {
    required bool locked,
    bool raiseCap = false,
  }) async {
    final row = start.row;
    final cap =
        (row.episodeCap ?? defaultEpisodeCap) + (raiseCap ? episodeCapStep : 0);
    final FeedFetchResult result;
    try {
      result = await _fetcher.fetch(
        Uri.parse(key),
        credentials: start.login,
        maxEpisodes: cap,
        // A login the user just typed must be proven by a fresh 200, which a
        // 304 for the stored copy would not do; raising the cap needs the
        // whole feed again.
        validators: start.explicit || raiseCap
            ? null
            : FeedValidators(etag: row.etag, lastModified: row.lastModified),
      );
    } catch (error, stack) {
      // Recorded first, then thrown here: an awaited Future<Never> in a catch
      // block crashed the Flutter 3.50 AOT compiler (linearscan.cc).
      final typed = await _recordFailure(
        key,
        row,
        error,
        locked: locked,
        explicit: start.explicit,
        record: !raiseCap,
      );
      Error.throwWithStackTrace(typed, stack);
    }
    if ((start.explicit || raiseCap) && result is FeedNotModified) {
      // Not recorded: the earlier problem (unauthorized) stays.
      throw const FeedFetchException(
        FeedFetchErrorKind.httpStatus,
        'unexpected 304 without validators',
        statusCode: 304,
      );
    }

    final List<Episode>? fresh;
    final written = _Written();
    try {
      fresh = await _inLock(key, locked, () async {
        final now = _clock().toUtc();
        switch (result) {
          case FeedNotModified():
            // The stored copy is still current: keep its validators.
            return await _touch(key, row, now, written: written)
                ? const <Episode>[]
                : null;
          case FeedUpdated(:final bodyHash, :final validators)
              when !raiseCap && bodyHash != null && bodyHash == row.bodyHash:
            // The host ignored the conditional request but sent the same
            // bytes: the new response's validators replace the old ones.
            return await _touch(
                  key,
                  row,
                  now,
                  validators: validators,
                  written: written,
                )
                ? const <Episode>[]
                : null;
          case FeedUpdated():
            return _store(
              key,
              result,
              now,
              expected: row,
              written: written,
              raiseCapTo: raiseCap ? cap : null,
            );
        }
      });
    } catch (error, stack) {
      // Recorded first, then thrown here: an awaited Future<Never> in a catch
      // block crashed the Flutter 3.50 AOT compiler (linearscan.cc).
      final typed = await _recordFailure(
        key,
        row,
        error,
        locked: locked,
        explicit: start.explicit,
        record: !raiseCap,
      );
      Error.throwWithStackTrace(typed, stack);
    }
    if (fresh != null && start.explicit) {
      try {
        await _saveLoginOrThrow(key, start.login!);
        // Only while the row is still the revision this sign-in wrote: if
        // another isolate replaced the subscription meanwhile, this attempt is
        // superseded (retried by [_signIn]), never reported as a success.
        if (!await _setUsesCredentialsIf(key, written.revision!)) return null;
      } on FeedFetchException {
        // The write above cleared the problem, but the login is not stored:
        // the next automatic refresh would fail again, so keep the sign-in
        // prompt (the caller holds the feed lock).
        await _restoreUnauthorized(key, written.revision!);
        rethrow;
      }
    }
    return fresh;
  }

  @override
  Future<RefreshSummary> refreshAll({
    void Function(RefreshProgress progress)? onProgress,
  }) async {
    final rows = await (_db.select(
      _db.podcasts,
    )..where((p) => p.removed.equals(false))).get();
    final fresh = List<List<NewEpisode>>.filled(rows.length, const []);
    var failed = 0;
    var attempted = 0;
    var reached = false;
    var next = 0;
    var done = 0;
    onProgress?.call(RefreshProgress(0, rows.length));
    Future<void> worker() async {
      while (next < rows.length) {
        final i = next++;
        final url = Uri.parse(rows[i].feedUrl);
        var counted = false; // each feed counts once, whatever throws later
        try {
          final outcome = await _refreshAuto(
            rows[i].feedUrl,
            userInitiated: false,
          );
          if (outcome.attempted) {
            attempted++;
            counted = true;
          }
          if (outcome.attempted) reached = true;
          final episodes = outcome.episodes;
          if (episodes.isEmpty) continue;
          var title = rows[i].title;
          try {
            title = (await _activeRow(rows[i].feedUrl))?.title ?? title;
          } catch (_) {}
          fresh[i] = [
            for (final e in episodes)
              NewEpisode(feedUrl: url, podcastTitle: title, episode: e),
          ];
        } catch (error) {
          if (!counted) attempted++;
          failed++;
          // Any answer from a server (an error status, a refused login) means
          // the device was online; only network and timeout failures do not.
          if (error is FeedFetchException &&
              error.kind != FeedFetchErrorKind.network &&
              error.kind != FeedFetchErrorKind.timeout) {
            reached = true;
          }
        } finally {
          done++;
          onProgress?.call(RefreshProgress(done, rows.length));
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < min(_maxConcurrentRefreshes, rows.length); i++)
        worker(),
    ]);
    return RefreshSummary(
      newEpisodes: [...fresh.expand((l) => l)],
      failed: failed,
      attempted: attempted,
      reachedNetwork: reached,
    );
  }

  @override
  Stream<RefreshProblem?> watchRefreshProblem(Uri feedUrl) {
    final key = normalizeFeedUrl(feedUrl).toString();
    return (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(key))).watchSingleOrNull().map((row) {
      if (row == null || row.removed) return null;
      final kind = row.refreshError;
      if (kind == null) return null;
      if (kind == FeedFetchErrorKind.unauthorized.name) {
        return RefreshProblem.unauthorized;
      }
      if (kind == _loginUnreadableMarker) return RefreshProblem.loginUnreadable;
      return RefreshProblem.failed;
    }).distinct();
  }

  @override
  Stream<Set<Uri>> watchLoginUnreadableFeeds() =>
      (_db.select(_db.podcasts)..where(
            (p) =>
                p.removed.equals(false) &
                p.refreshError.equals(_loginUnreadableMarker),
          ))
          .watch()
          .map((rows) => {for (final r in rows) Uri.parse(r.feedUrl)})
          .distinct(setEquals);

  Future<PodcastRow?> _activeRow(String key) =>
      (_db.select(_db.podcasts)
            ..where((p) => p.feedUrl.equals(key) & p.removed.equals(false)))
          .getSingleOrNull();

  /// Whether the stored row is still the revision [expected] a refresh
  /// started from: present, subscribed, and with the same `revision` (every
  /// subscribe, unsubscribe and refresh write adds 1 to it). It reads the
  /// database, so it also holds against another isolate, and it does not
  /// depend on the clock.
  bool _isCurrent(PodcastRow? row, PodcastRow expected) =>
      row != null && !row.removed && row.revision == expected.revision;

  /// Records a successful refresh that changed nothing. False when the row is
  /// not the [expected] revision any more.
  Future<bool> _touch(
    String key,
    PodcastRow expected,
    DateTime now, {
    FeedValidators? validators,
    _Written? written,
  }) => _db.transaction(() async {
    final row = await (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
    if (!_isCurrent(row, expected)) return false;
    written?.revision = row!.revision + 1;
    await (_db.update(_db.podcasts)..where((p) => p.feedUrl.equals(key))).write(
      PodcastsCompanion(
        revision: Value(row!.revision + 1),
        lastRefreshedAt: Value(now),
        refreshError: const Value(null),
        etag: validators == null
            ? const Value.absent()
            : Value(validators.etag),
        lastModified: validators == null
            ? const Value.absent()
            : Value(validators.lastModified),
      ),
    );
    return true;
  });

  /// Stores the failure of a refresh started from [expected] and returns the
  /// error the caller throws: a [FeedFetchException] as it is, anything else as a
  /// fixed-message `network` one (the original text may hold URLs or
  /// credentials). The write is best effort, and skipped when the row is not
  /// the [expected] revision any more.
  Future<FeedFetchException> _recordFailure(
    String key,
    PodcastRow expected,
    Object error, {
    required bool locked,
    required bool explicit,
    bool record = true,
  }) async {
    final typed = error is FeedFetchException
        ? error
        : const FeedFetchException(
            FeedFetchErrorKind.network,
            'network error while refreshing the feed',
          );
    // A "Load more" that fails changes nothing, not even the problem notice.
    if (!record) return typed;
    try {
      await _inLock(
        key,
        locked,
        () => _db.transaction(() async {
          final row = await (_db.select(
            _db.podcasts,
          )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
          if (!_isCurrent(row, expected)) return;
          // A sign-in that fails for another reason than "unauthorized" does
          // not hide the prompt that brought the user here.
          if (explicit &&
              typed.kind != FeedFetchErrorKind.unauthorized &&
              row!.refreshError == FeedFetchErrorKind.unauthorized.name) {
            return;
          }
          await (_db.update(
            _db.podcasts,
          )..where((p) => p.feedUrl.equals(key))).write(
            PodcastsCompanion(
              revision: Value(row!.revision + 1),
              refreshError: Value(typed.kind.name),
            ),
          );
        }),
      );
    } catch (_) {}
    return typed;
  }

  Future<T> _inLock<T>(String key, bool held, Future<T> Function() body) =>
      held ? body() : _locked(key, body);

  /// Runs [body] after every earlier call for the same [key] finished, so
  /// subscribe, unsubscribe and the write phase of a refresh of one feed (with
  /// their keychain and download-file work) never interleave inside this
  /// process. The network fetch is outside it. Other isolates are covered by
  /// [_isCurrent].
  Future<T> _locked<T>(String key, Future<T> Function() body) async {
    final previous = _tails[key];
    final done = Completer<void>();
    final tail = done.future;
    _tails[key] = tail;
    if (previous != null) await previous;
    try {
      return await body();
    } finally {
      done.complete();
      if (identical(_tails[key], tail)) _tails.remove(key);
    }
  }

  /// The one path that stores a fetched feed, for [subscribe] (with a
  /// [deviceId]: the podcast row is created or replaced and stamped) and for
  /// [refresh] (without: only the feed's own fields change; `added_at`,
  /// `removed`, `updated_at` and `device_id` stay, and a podcast that is not
  /// subscribed any more, or not the [expected] revision any more (see
  /// [_isCurrent]), is not written at all, which makes this return null).
  ///
  /// A subscribe stamps `added_at` and `updated_at` with `allocateStamp` (the
  /// device clock corrected by the learned server offset, which is what orders
  /// the change against other devices) and records the subscription in the
  /// sync outbox; a refresh never does, whatever it changes.
  ///
  /// Episodes are rewritten in feed order; a known GUID keeps its
  /// `first_seen_at`, an unknown one gets [now]. Returns the unknown ones.
  ///
  /// With [raiseCapTo] (a refresh only; see [loadMoreEpisodes]) the podcast's
  /// `episode_cap` becomes that. Of the unknown episodes, each one not newer than the oldest episode stored
  /// before (or without a date) gets [loadedBackSeenAt] as `first_seen_at`, so
  /// neither the auto-download nor New episodes treats it as new, and it is
  /// not returned; a newer one is an ordinary newcomer. A marked episode that
  /// later leaves the window and returns through a refresh is stamped [now]
  /// like any newcomer (the marker lives on the row).
  Future<List<Episode>?> _store(
    String key,
    FeedUpdated updated,
    DateTime now, {
    String? deviceId,
    PodcastRow? expected,
    _Written? written,
    int? raiseCapTo,
  }) {
    final podcast = updated.podcast;
    return _db.transaction<List<Episode>?>(() async {
      final existing = await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
      if (deviceId != null) {
        final stamp = await _db.allocateStamp(
          _clock(),
          after: existing?.updatedAt,
        );
        await _db
            .into(_db.podcasts)
            .insertOnConflictUpdate(
              PodcastsCompanion.insert(
                feedUrl: key,
                title: podcast.title,
                author: Value(podcast.author),
                description: Value(podcast.description),
                link: Value(podcast.link?.toString()),
                imageUrl: Value(podcast.imageUrl?.toString()),
                language: Value(podcast.language),
                fundingUrl: Value(podcast.fundingUrl),
                fundingText: Value(podcast.fundingText),
                feedEpisodeCount: Value(podcast.totalEpisodes),
                type: podcast.type.name,
                addedAt: existing?.addedAt ?? stamp,
                removed: const Value(false),
                updatedAt: stamp,
                deviceId: deviceId,
                etag: Value(updated.validators.etag),
                lastModified: Value(updated.validators.lastModified),
                bodyHash: Value(updated.bodyHash),
                lastRefreshedAt: Value(now),
                refreshError: const Value(null),
                revision: Value((existing?.revision ?? 0) + 1),
                // Set to true after the login is saved (see [subscribe]).
                usesCredentials: const Value(false),
              ),
            );
        written?.revision = (existing?.revision ?? 0) + 1;
        await _db.enqueueSync(SyncKind.subscription, key);
      } else {
        if (!_isCurrent(existing, expected!)) return null;
        written?.revision = existing!.revision + 1;
        await (_db.update(
          _db.podcasts,
        )..where((p) => p.feedUrl.equals(key))).write(
          PodcastsCompanion(
            revision: Value(existing!.revision + 1),
            title: Value(podcast.title),
            author: Value(podcast.author),
            description: Value(podcast.description),
            link: Value(podcast.link?.toString()),
            imageUrl: Value(podcast.imageUrl?.toString()),
            language: Value(podcast.language),
            fundingUrl: Value(podcast.fundingUrl),
            fundingText: Value(podcast.fundingText),
            feedEpisodeCount: Value(podcast.totalEpisodes),
            episodeCap: raiseCapTo == null
                ? const Value.absent()
                : Value(raiseCapTo),
            type: Value(podcast.type.name),
            etag: Value(updated.validators.etag),
            lastModified: Value(updated.validators.lastModified),
            bodyHash: Value(updated.bodyHash),
            lastRefreshedAt: Value(now),
            refreshError: const Value(null),
          ),
        );
      }
      // S11: an episode that has a download (in any state) stays stored even
      // when the feed dropped it, so the offline copy still plays and a failed
      // download can be retried. It goes after the feed's own episodes.
      final inFeed = {for (final e in podcast.episodes) e.guid};
      final downloaded = {
        for (final d in await (_db.select(
          _db.downloads,
        )..where((d) => d.feedUrl.equals(key))).get())
          d.guid,
      };
      // The user still needs an episode that is queued or in progress (started,
      // not played), so those stay too.
      final queued = {
        for (final q in await (_db.select(
          _db.queueItems,
        )..where((q) => q.feedUrl.equals(key))).get())
          q.guid,
      };
      final started = {
        for (final st
            in await (_db.select(_db.episodeStates)..where(
                  (st) =>
                      st.feedUrl.equals(key) &
                      st.positionMs.isBiggerThanValue(0) &
                      st.played.equals(false),
                ))
                .get())
          st.guid,
      };
      // Transcript text the listener opened or generated outlives the audio
      // (a deleted download keeps it), so its episode stays too, or
      // reindexEpisodes would prune the lines. A refused entry is no data.
      final transcribed = {
        for (final r
            in await _db
                .customSelect(
                  "SELECT guid FROM transcript_indexed WHERE feed_url = ?1 "
                  "AND source <> 'refused' UNION "
                  "SELECT guid FROM generated_transcripts WHERE feed_url = ?1 "
                  "AND removed = 0",
                  variables: [Variable.withString(key)],
                )
                .get())
          r.read<String>('guid'),
      };
      final previous =
          await (_db.select(_db.episodes)
                ..where((e) => e.feedUrl.equals(key))
                ..orderBy([(e) => OrderingTerm.asc(e.feedIndex)]))
              .get();
      final firstSeen = {for (final e in previous) e.guid: e.firstSeenAt};
      // "Load more": only an episode not newer than the oldest stored one comes from
      // beyond the old window; one newer than that is an ordinary newcomer.
      final oldestStored = previous
          .map((e) => e.publishedAt)
          .nonNulls
          .fold<DateTime?>(
            null,
            (oldest, at) => oldest == null || at.isBefore(oldest) ? at : oldest,
          );
      bool loadedBack(Episode e) =>
          raiseCapTo != null &&
          oldestStored != null &&
          (e.publishedAt == null || !e.publishedAt!.isAfter(oldestStored));
      final kept = [
        for (final e in previous)
          if (!inFeed.contains(e.guid) &&
              (downloaded.contains(e.guid) ||
                  queued.contains(e.guid) ||
                  started.contains(e.guid) ||
                  transcribed.contains(e.guid)))
            e,
      ];
      await (_db.delete(
        _db.episodes,
      )..where((e) => e.feedUrl.equals(key))).go();
      await _db.batch((batch) {
        batch.insertAll(_db.episodes, [
          for (var i = 0; i < podcast.episodes.length; i++)
            episodeToCompanion(key, i, podcast.episodes[i]).copyWith(
              firstSeenAt: Value(
                firstSeen.containsKey(podcast.episodes[i].guid)
                    ? firstSeen[podcast.episodes[i].guid]
                    : loadedBack(podcast.episodes[i])
                    ? loadedBackSeenAt
                    : now,
              ),
            ),
          for (var i = 0; i < kept.length; i++)
            kept[i]
                .toCompanion(true)
                .copyWith(feedIndex: Value(podcast.episodes.length + i)),
        ], mode: InsertMode.insertOrReplace);
      });
      // The full-text index follows the episodes, in the same transaction
      // (the podcast row is already active here).
      await _db.reindexEpisodes(key, notes: updated.searchNotes);
      // What the feed says about recommendations, people and highlights
      // follows the feed too (the episodes kept without being in it lose
      // their people and soundbites).
      await _db.replaceDiscoveryData(key, podcast);
      return [
        for (final e in podcast.episodes)
          if (!firstSeen.containsKey(e.guid) && !loadedBack(e)) e,
      ];
    });
  }

  // Writes and deletes are best effort: a locked or broken keychain never
  // fails a subscription or a refresh. Reading is not: see
  // [CredentialStoreUnavailable].

  /// The stored login. Throws [CredentialStoreUnavailable] on any read
  /// failure, or when there is no store, so the caller never sends a request
  /// without a login that is in fact stored.
  Future<FeedCredentials?> _readCredentials(String key) async {
    final store = _credentialStore;
    if (store == null) throw const CredentialStoreUnavailable();
    try {
      return await store.read(Uri.parse(key));
    } catch (_) {
      throw const CredentialStoreUnavailable();
    }
  }

  /// Whether the login was saved.
  Future<bool> _saveCredentials(String key, FeedCredentials login) async {
    try {
      await _credentialStore?.write(Uri.parse(key), login);
      return _credentialStore != null;
    } catch (_) {
      return false;
    }
  }

  /// Sets `uses_credentials` of [key] to true as a new revision, but only if
  /// the row is active and still at [revision] (the one the caller's own write
  /// produced): after an awaited keychain call another subscription may have
  /// replaced it, and its flag must not be touched. Returns whether it was set.
  Future<bool> _setUsesCredentialsIf(String key, int revision) =>
      _db.transaction(() async {
        final row = await _activeRow(key);
        if (row == null || row.revision != revision) return false;
        await (_db.update(
          _db.podcasts,
        )..where((p) => p.feedUrl.equals(key))).write(
          PodcastsCompanion(
            usesCredentials: const Value(true),
            revision: Value(row.revision + 1),
          ),
        );
        return true;
      });

  /// Saves the login the user just typed; unlike the best-effort saves, a
  /// failure fails the sign-in, so the dialog never closes on a login that
  /// was not kept.
  /// Best effort: marks an active [key] as needing a sign-in again, as a new
  /// revision, only while the row is still at [expectedRevision] (a stale
  /// failure never touches a replacement subscription). Call it under the
  /// feed lock.
  Future<void> _restoreUnauthorized(String key, int expectedRevision) =>
      _markProblem(
        key,
        expectedRevision,
        FeedFetchErrorKind.unauthorized.name,
        keepUnauthorized: false,
      );

  /// Best effort: an automatic refresh skipped [key] because its saved login
  /// cannot be read (no request was sent). Records `loginUnreadable` so the
  /// podcast screen and the library say so, without replacing an
  /// `unauthorized` that already offers the same way out. Skipped when the
  /// row changed since [revision] (read before the keychain call).
  Future<void> _recordLoginUnreadable(String key, int? revision) async {
    if (revision == null) return;
    await _locked(
      key,
      () => _markProblem(
        key,
        revision,
        _loginUnreadableMarker,
        keepUnauthorized: true,
      ),
    );
  }

  Future<void> _markProblem(
    String key,
    int expectedRevision,
    String problem, {
    required bool keepUnauthorized,
  }) async {
    try {
      await _db.customUpdate(
        'UPDATE podcasts SET refresh_error = ?, revision = revision + 1 '
        'WHERE feed_url = ? AND removed = 0 AND revision = ?'
        '${keepUnauthorized ? ' AND (refresh_error IS NULL OR refresh_error <> ?)' : ''}',
        variables: [
          Variable.withString(problem),
          Variable.withString(key),
          Variable.withInt(expectedRevision),
          if (keepUnauthorized)
            Variable.withString(FeedFetchErrorKind.unauthorized.name),
        ],
        updates: {_db.podcasts},
      );
    } catch (_) {}
  }

  /// A failed write may mean the entry itself is unreadable (a value that
  /// cannot be decrypted, as on Android after a restore): the entry is
  /// deleted and the write is tried once more. If the delete or the retry
  /// fails, the sign-in fails.
  Future<void> _saveLoginOrThrow(String key, FeedCredentials login) async {
    final uri = Uri.parse(key);
    try {
      try {
        await _credentialStore!.write(uri, login);
      } catch (_) {
        await _credentialStore!.delete(uri);
        await _credentialStore.write(uri, login);
      }
    } catch (_) {
      throw const FeedFetchException(
        FeedFetchErrorKind.network,
        'could not save the login on this device',
      );
    }
  }

  Future<void> _deleteCredentials(String key) async {
    try {
      await _credentialStore?.delete(Uri.parse(key));
    } catch (_) {}
  }

  @override
  Future<void> cleanUpRemoteUnsubscribe(Uri feedUrl, int revision) {
    final key = normalizeFeedUrl(feedUrl).toString();
    // Under the feed lock: a subscribe of this feed waits for it, so the
    // check and the deletes can never interleave with a resubscribe.
    return _locked(key, () async {
      final row = await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
      if (row == null || !row.removed || row.revision != revision) return;
      try {
        await _downloads?.deletePodcast(feedUrl);
      } catch (_) {}
      await _deleteCredentials(key);
    });
  }

  @override
  Future<void> unsubscribe(Uri feedUrl) async {
    final key = normalizeFeedUrl(feedUrl).toString();
    final deviceId = await _db.deviceId();
    // One locked step: a resubscribe waits until the downloads and the login
    // of this subscription are gone, so it can never lose its own.
    await _locked(key, () async {
      await _db.transaction(() async {
        final existing = await (_db.select(
          _db.podcasts,
        )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
        if (existing != null && !existing.removed) {
          final now = await _db.allocateStamp(
            _clock(),
            after: existing.updatedAt,
          );
          await (_db.update(
            _db.podcasts,
          )..where((p) => p.feedUrl.equals(key))).write(
            PodcastsCompanion(
              removed: const Value(true),
              updatedAt: Value(now),
              deviceId: Value(deviceId),
              usesCredentials: const Value(false),
              revision: Value(existing.revision + 1),
            ),
          );
          await _db.enqueueSync(SyncKind.subscription, key);
        }
        // Unified search: an unsubscribed podcast leaves the episode index
        // (its episodes stay stored); subscribing again rebuilds it.
        await _db.unindexEpisodes(key);
        // S8: its episodes leave the Up Next queue, in the same transaction.
        final rows = await (_db.select(
          _db.queueItems,
        )..where((q) => q.feedUrl.equals(key))).get();
        if (rows.isEmpty) return;
        await (_db.delete(
          _db.queueItems,
        )..where((q) => q.feedUrl.equals(key))).go();
        await _db.renumberQueue();
        // Only entries the server is given make a change of the shared queue:
        // dropping private ones (a guid with credentials, S8 of build 22)
        // must not push this device's older view over another device's.
        if (rows.any(
          (r) => !DriftQueueRepository.staysOnDevice(r.feedUrl, r.guid),
        )) {
          await _db.stampQueue(_clock(), deviceId);
        }
      });
      // S11: its downloads go too. Files cannot join the transaction; a
      // failure here never undoes the unsubscribe, and start-up removes the
      // downloads of unsubscribed podcasts (the tombstone is already stored).
      try {
        await _downloads?.deletePodcast(feedUrl);
      } catch (_) {}
      // S7: its login goes too (best effort: a failed delete can leave it).
      await _deleteCredentials(key);
    });
  }
}

/// The revision a write produced, reported back by the transaction.
class _Written {
  int? revision;
}

/// What a refresh starts from: the row (its `revision` is the one to find
/// again before writing) and the login to fetch with; [explicit] when the
/// user just typed it.
class _Start {
  const _Start(this.row, this.login, {required this.explicit});

  final PodcastRow row;
  final FeedCredentials? login;
  final bool explicit;
}

/// Episodes of one feed in the [DriftPodcastRepository.watchSubscriptions]
/// cache, with the signature they were read at.
class _FeedEpisodes {
  _FeedEpisodes(this.signature, this.episodes);

  final String signature;
  final List<Episode> episodes;
}

/// An episode read of [DriftPodcastRepository._withEpisodes] that is running,
/// for the feeds' signature [signature].
class _PendingRead {
  _PendingRead(this.signature, this.read);

  final String signature;
  final Future<Map<String, List<Episode>>> read;
}

/// State of one [DriftPodcastRepository.watchSubscriptions] listener.
///
/// The table updates are only a trigger: each run reads the current podcast
/// rows, so a late trigger never shows an older state. Per feed the repository
/// caches the episodes with the signature they were read at, for all
/// listeners; a feed with the same signature reuses its list, a feed that left
/// is dropped. A run that
/// finds the same rows and signatures as the last emission emits nothing.
/// After [close] nothing is queried; when the database is closed the update
/// stream ends and the listener's stream completes.
class _SubscriptionsWatch {
  _SubscriptionsWatch(this._repository, this._controller, {this.home = false});

  /// Emits [DriftPodcastRepository.watchHomePodcasts] instead of the full list.
  final bool home;

  final DriftPodcastRepository _repository;
  final MultiStreamController<List<Podcast>> _controller;

  StreamSubscription<Set<TableUpdate>>? _updates;

  /// The rows of the last emission as [_shown] them.
  List<PodcastRow>? _lastRows;
  Map<String, String>? _lastSignatures;
  List<String>? _lastHomeKeys;
  bool _closed = false;
  bool _running = false;
  bool _again = false;

  AppDatabase get _db => _repository._db;

  void start() {
    _updates = _db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            _db.podcasts,
            _db.episodes,
            if (home) _db.episodeStates,
          ]),
        )
        // The update stream ends when the database is closed: complete the
        // listener's stream and read nothing more.
        .listen((_) => _changed(), onDone: _upstreamEnded);
    _run();
  }

  void _upstreamEnded() {
    if (_closed) return;
    _closed = true;
    _controller.closeSync();
  }

  void _changed() {
    if (_closed) return;
    _run();
  }

  Future<void> close() {
    _closed = true;
    return _updates?.cancel() ?? Future.value();
  }

  Future<void> _run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _emitCurrent();
      } while (_again && !_closed);
    } finally {
      _running = false;
    }
  }

  /// [row] without the refresh state a refresh writes even when the feed did
  /// not change (validators, time and error of the last refresh, revision):
  /// no [Podcast] carries it, so a change to it alone must not rebuild every
  /// listener. The refresh error has its own streams.
  static PodcastRow _shown(PodcastRow row) => row.copyWith(
    etag: const Value(null),
    lastModified: const Value(null),
    lastRefreshedAt: const Value(null),
    refreshError: const Value(null),
    revision: 0,
  );

  /// Home's stream: the rows and signatures decide as above, and the episodes
  /// it carries (which a started episode can change without any write to
  /// `episodes`) too; a run that finds all the same emits nothing, so a
  /// position save during playback wakes no listener.
  Future<void> _emitHome(
    List<PodcastRow> rows,
    List<PodcastRow> shown,
    Map<String, String> signatures,
  ) async {
    final since = _repository._clock().toUtc().subtract(
      newEpisodeWindow + const Duration(days: 1),
    );
    final byFeed = await _repository._homeEpisodes(since);
    if (_closed) return;
    final keys = [
      for (final r in rows)
        for (final e in byFeed[r.feedUrl] ?? const <Episode>[])
          '${r.feedUrl}\n${e.guid}',
    ];
    final lastRows = _lastRows;
    final lastSignatures = _lastSignatures;
    final lastKeys = _lastHomeKeys;
    if (lastRows != null &&
        lastSignatures != null &&
        lastKeys != null &&
        listEquals(lastRows, shown) &&
        mapEquals(lastSignatures, signatures) &&
        listEquals(lastKeys, keys)) {
      return;
    }
    _lastRows = shown;
    _lastSignatures = signatures;
    _lastHomeKeys = keys;
    _controller.addSync(
      List.unmodifiable([
        for (final r in rows)
          podcastFromRow(r, byFeed[r.feedUrl] ?? const <Episode>[]),
      ]),
    );
  }

  Future<void> _emitCurrent() async {
    if (_closed) return;
    try {
      final rows = _repository._byTitle([
        for (final r
            in await _db
                .customSelect('SELECT * FROM podcasts WHERE removed = 0')
                .get())
          _db.podcasts.map(r.data),
      ]);
      if (_closed) return;
      final signatures = await _repository._signatures(rows);
      if (_closed) return;
      final shown = [for (final r in rows) _shown(r)];
      if (home) {
        await _emitHome(rows, shown, signatures);
        return;
      }
      final lastRows = _lastRows;
      final lastSignatures = _lastSignatures;
      if (lastRows != null &&
          lastSignatures != null &&
          listEquals(lastRows, shown) &&
          mapEquals(lastSignatures, signatures)) {
        return;
      }
      final podcasts = await _repository._withEpisodes(rows, signatures);
      if (_closed) return;
      _lastRows = shown;
      _lastSignatures = signatures;
      _controller.addSync(podcasts);
    } catch (error, stack) {
      if (!_closed) _controller.addErrorSync(error, stack);
    }
  }
}
