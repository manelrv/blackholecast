import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../data/database/app_database.dart';
import '../data/database/sync_keys.dart';
import '../domain/feed_credentials.dart';
import '../domain/feed_refresh.dart';
import '../domain/podcast.dart';
import '../domain/podcast_repository.dart';

/// Where the time of the last refresh of every feed is kept between app
/// starts (T3 of `odd/tasks/build-23.md`).
abstract interface class RefreshStampStore {
  /// The stored time, null when there is none.
  Future<DateTime?> read();

  Future<void> write(DateTime at);
}

/// [RefreshStampStore] in the device's settings table
/// ([LocalSettings.lastFullRefresh]); nothing is synced.
class SettingsRefreshStampStore implements RefreshStampStore {
  SettingsRefreshStampStore(this._db);

  final AppDatabase _db;

  @override
  Future<DateTime?> read() async {
    final row =
        await (_db.select(_db.settings)
              ..where((s) => s.key.equals(LocalSettings.lastFullRefresh)))
            .getSingleOrNull();
    return row == null ? null : DateTime.tryParse(row.value)?.toUtc();
  }

  @override
  Future<void> write(DateTime at) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LocalSettings.lastFullRefresh,
          value: at.toUtc().toIso8601String(),
        ),
      );
}

/// Starts feed refreshes from the UI: shares a running refresh and skips the
/// automatic ones that came too soon after the last.
class FeedRefreshController {
  FeedRefreshController(
    this._repository, {
    DateTime Function()? clock,
    this._onRefreshed,
    this._stampStore,
  }) : _clock = clock ?? DateTime.now;

  /// A refresh older than this is stale (S6).
  static const staleAfter = Duration(minutes: 15);

  final PodcastRepository _repository;
  final DateTime Function() _clock;

  /// Keeps [_lastStarted] across app starts (null: in memory only).
  final RefreshStampStore? _stampStore;

  /// Called after every foreground refresh that finished (not after a failed
  /// or skipped one): the app starts the auto-downloads here (S11). Its
  /// failures are dropped.
  final Future<void> Function()? _onRefreshed;

  /// Progress of the refresh-all that is running (from the repository's own
  /// run, 4 feeds at a time); null when none runs.
  final ValueNotifier<RefreshProgress?> progress = ValueNotifier(null);

  Future<RefreshSummary>? _running;
  DateTime? _lastStarted;
  Future<void>? _stampLoading;
  bool _stampRead = false;

  /// Refreshes every subscription. While a refresh runs, returns that same
  /// future instead of starting another. With [onlyIfStale], does nothing
  /// (and returns an empty summary) when a refresh that reached the network (not
  /// an all-failed run with no server answering) started less than
  /// [staleAfter] ago, in this process or, through the [RefreshStampStore], in
  /// an earlier one; the user's own pull-to-refresh is never skipped.
  Future<RefreshSummary> refreshAll({bool onlyIfStale = false}) {
    final running = _running;
    if (running != null) return running;
    final store = _stampStore;
    if (onlyIfStale && store != null && !_stampRead) {
      // First stale check of this process: the stored marker decides, so wait
      // for it once (callers meanwhile share the read).
      return (_stampLoading ??= _loadStamp(
        store,
      )).then((_) => refreshAll(onlyIfStale: true));
    }
    final last = _lastStarted;
    if (onlyIfStale && last != null && _clock().difference(last) < staleAfter) {
      return Future.value(const RefreshSummary(newEpisodes: [], failed: 0));
    }
    final started = _clock();
    final future = _repository.refreshAll(
      onProgress: (value) => progress.value = value,
    );
    _running = future;
    // The staleness stamp counts a refresh that reached the network: when
    // every attempted feed failed without any server answering (offline), the
    // next resume tries again; a dead feed that does answer with an error
    // does not make every resume refresh everything.
    unawaited(
      future.then<void>((summary) {
        if (!summary.allFailed || summary.reachedNetwork) {
          _lastStarted = started;
          // Only a run that fetched feeds is remembered across starts: an
          // empty library or all feeds skipped must not postpone the next
          // start's refresh.
          if (summary.attempted > 0) _storeStamp(started);
        }
      }, onError: (Object _) {}),
    );
    unawaited(
      future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(_running, future)) {
          _running = null;
          progress.value = null;
        }
      }),
    );
    unawaited(
      future.then<void>((_) => _afterRefresh(), onError: (Object _) {}),
    );
    return future;
  }

  Future<void> _loadStamp(RefreshStampStore store) async {
    try {
      final stored = await store.read();
      // A time after now comes from a clock that was set back: ignore it, or
      // no refresh would run until the clock catches up.
      if (stored != null && !stored.isAfter(_clock())) {
        _lastStarted ??= stored;
      }
    } catch (_) {
      // Unreadable: treated as never refreshed.
    } finally {
      _stampRead = true;
    }
  }

  void _storeStamp(DateTime at) {
    final store = _stampStore;
    if (store == null) return;
    unawaited(store.write(at).then<void>((_) {}, onError: (Object _) {}));
  }

  /// Refreshes one feed (pull-to-refresh on the podcast screen, the sign-in
  /// dialog); see [PodcastRepository.refresh]. A failure is rethrown.
  Future<List<Episode>> refresh(
    Uri feedUrl, {
    FeedCredentials? credentials,
  }) async {
    final fresh = await _repository.refresh(feedUrl, credentials: credentials);
    _afterRefresh();
    return fresh;
  }

  void _afterRefresh() {
    final hook = _onRefreshed;
    if (hook == null) return;
    try {
      unawaited(hook().then<void>((_) {}, onError: (Object _) {}));
    } catch (_) {
      // A hook that fails never fails the refresh.
    }
  }
}
