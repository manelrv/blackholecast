import 'dart:async';

import '../domain/feed_refresh.dart';
import '../domain/podcast_repository.dart';

/// Starts feed refreshes from the UI: shares a running refresh and skips the
/// automatic ones that came too soon after the last.
class FeedRefreshController {
  FeedRefreshController(this._repository, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// A refresh older than this is stale (S6).
  static const staleAfter = Duration(minutes: 15);

  final PodcastRepository _repository;
  final DateTime Function() _clock;

  Future<RefreshSummary>? _running;
  DateTime? _lastStarted;

  /// Refreshes every subscription. While a refresh runs, returns that same
  /// future instead of starting another. With [onlyIfStale], does nothing
  /// (and returns an empty summary) when a refresh that was not an all-failed
  /// run started in this process less than [staleAfter] ago; the user's own pull-to-refresh is never
  /// skipped.
  Future<RefreshSummary> refreshAll({bool onlyIfStale = false}) {
    final running = _running;
    if (running != null) return running;
    final last = _lastStarted;
    if (onlyIfStale && last != null && _clock().difference(last) < staleAfter) {
      return Future.value(const RefreshSummary(newEpisodes: [], failed: 0));
    }
    final started = _clock();
    final future = _repository.refreshAll();
    _running = future;
    // The staleness stamp counts only a refresh that reached some feed: when
    // every attempted feed failed (offline), the next resume tries again.
    unawaited(
      future.then<void>((summary) {
        if (!summary.allFailed) _lastStarted = started;
      }, onError: (Object _) {}),
    );
    unawaited(
      future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(_running, future)) _running = null;
      }),
    );
    return future;
  }
}
