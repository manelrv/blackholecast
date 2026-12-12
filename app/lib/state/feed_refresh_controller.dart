import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../domain/feed_credentials.dart';
import '../domain/feed_refresh.dart';
import '../domain/podcast.dart';
import '../domain/podcast_repository.dart';

/// Starts feed refreshes from the UI: shares a running refresh and skips the
/// automatic ones that came too soon after the last.
class FeedRefreshController {
  FeedRefreshController(
    this._repository, {
    DateTime Function()? clock,
    this._onRefreshed,
  }) : _clock = clock ?? DateTime.now;

  /// A refresh older than this is stale (S6).
  static const staleAfter = Duration(minutes: 15);

  final PodcastRepository _repository;
  final DateTime Function() _clock;

  /// Called after every foreground refresh that finished (not after a failed
  /// or skipped one): the app starts the auto-downloads here (S11). Its
  /// failures are dropped.
  final Future<void> Function()? _onRefreshed;

  /// Progress of the refresh-all that is running (from the repository's own
  /// run, 4 feeds at a time); null when none runs.
  final ValueNotifier<RefreshProgress?> progress = ValueNotifier(null);

  Future<RefreshSummary>? _running;
  DateTime? _lastStarted;

  /// Refreshes every subscription. While a refresh runs, returns that same
  /// future instead of starting another. With [onlyIfStale], does nothing
  /// (and returns an empty summary) when a refresh that reached the network (not
  /// an all-failed run with no server answering) started in this process less
  /// than [staleAfter] ago; the user's own pull-to-refresh is never skipped.
  Future<RefreshSummary> refreshAll({bool onlyIfStale = false}) {
    final running = _running;
    if (running != null) return running;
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
