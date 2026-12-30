import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart'
    show FeedFetchException, FeedFetchErrorKind, FeedUpdated;
import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

class SubscribeCall {
  SubscribeCall(this.feedUrl, this.credentials, [this.previewFeed]);
  final Uri feedUrl;
  final FeedCredentials? credentials;
  final FeedUpdated? previewFeed;
}

class RefreshCall {
  RefreshCall(this.feedUrl, this.credentials);
  final Uri feedUrl;
  final FeedCredentials? credentials;
}

/// Repository double for widget tests: no network.
///
/// [subscribe] records the call, then waits for [gate] if set, throws [error]
/// if set, else stores and returns [result] (or a podcast built from the URL).
class FakePodcastRepository implements PodcastRepository {
  FakePodcastRepository([Iterable<Podcast> initial = const []]) {
    for (final p in initial) {
      _byKey[normalizeFeedUrl(p.feedUrl)] = p;
    }
  }

  final _byKey = <Uri, Podcast>{};
  final _changes = StreamController<List<Podcast>>.broadcast();
  final subscribeCalls = <SubscribeCall>[];
  final unsubscribeCalls = <Uri>[];

  Podcast? result;
  Object? error;

  /// Per-URL failure for [subscribe] (checked after [error]): the error to
  /// throw, or null to succeed.
  Object? Function(Uri feedUrl)? subscribeFailure;
  Future<void>? gate;

  final refreshCalls = <RefreshCall>[];
  int refreshAllCalls = 0;

  /// The progress callback of the last [refreshAll]; tests call it to play
  /// feeds finishing.
  void Function(RefreshProgress progress)? lastOnProgress;

  /// Thrown by [refreshAll] when set.
  Object? refreshAllError;

  /// Waited for by [refresh] and [refreshAll] after recording the call.
  Future<void>? refreshGate;

  /// Decides whether a [refresh] fails: the error to throw, or null to
  /// succeed. Receives the explicit credentials of the call.
  Object? Function(FeedCredentials? credentials)? refreshFailure;

  /// What a successful [refresh] stores (replacing the podcast). The returned
  /// new episodes are those whose GUID the stored podcast did not have.
  Podcast? refreshedPodcast;

  /// What [refreshAll] returns.
  RefreshSummary refreshAllResult = const RefreshSummary(
    newEpisodes: [],
    failed: 0,
  );

  final _problems = <Uri, RefreshProblem?>{};
  final _problemChanges = StreamController<Uri>.broadcast();

  /// Sets the refresh problem [watchRefreshProblem] reports for [feedUrl].
  void setProblem(Uri feedUrl, RefreshProblem? problem) {
    _problems[normalizeFeedUrl(feedUrl)] = problem;
    _problemChanges.add(normalizeFeedUrl(feedUrl));
  }

  List<Podcast> _snapshot() {
    final list = _byKey.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return list;
  }

  @override
  Stream<List<Podcast>> watchSubscriptions() => _subscriptionsStream();

  /// The same data as [watchSubscriptions] (the fake has no cost to save);
  /// a test that subclasses [watchSubscriptions] to stay silent still gets
  /// Home's stream.
  @override
  Stream<List<Podcast>> watchHomePodcasts() => _subscriptionsStream();

  Stream<List<Podcast>> _subscriptionsStream() {
    late final StreamController<List<Podcast>> controller;
    StreamSubscription<List<Podcast>>? sub;
    controller = StreamController<List<Podcast>>(
      onListen: () {
        controller.add(_snapshot());
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<Podcast> subscribe(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedUpdated? previewFeed,
  }) async {
    subscribeCalls.add(SubscribeCall(feedUrl, credentials, previewFeed));
    await gate;
    final failure = error;
    if (failure != null) throw failure;
    final perUrl = subscribeFailure?.call(feedUrl);
    if (perUrl != null) throw perUrl;
    final podcast = result ?? Podcast(feedUrl: feedUrl, title: 'Fake podcast');
    _byKey[normalizeFeedUrl(feedUrl)] = podcast;
    _changes.add(_snapshot());
    return podcast;
  }

  @override
  Future<void> unsubscribe(Uri feedUrl) async {
    unsubscribeCalls.add(feedUrl);
    _byKey.remove(normalizeFeedUrl(feedUrl));
    _changes.add(_snapshot());
  }

  @override
  Future<List<Episode>> refresh(
    Uri feedUrl, {
    FeedCredentials? credentials,
  }) async {
    refreshCalls.add(RefreshCall(feedUrl, credentials));
    await refreshGate;
    final failure = refreshFailure?.call(credentials);
    if (failure != null) {
      setProblem(
        feedUrl,
        failure is FeedFetchException &&
                failure.kind == FeedFetchErrorKind.unauthorized
            ? RefreshProblem.unauthorized
            : RefreshProblem.failed,
      );
      throw failure;
    }
    setProblem(feedUrl, null);
    final key = normalizeFeedUrl(feedUrl);
    final updated = refreshedPodcast;
    final current = _byKey[key];
    if (updated == null || current == null) return const [];
    final known = {for (final e in current.episodes) e.guid};
    _byKey[key] = updated;
    _changes.add(_snapshot());
    return [
      for (final e in updated.episodes)
        if (!known.contains(e.guid)) e,
    ];
  }

  final loadMoreCalls = <Uri>[];

  /// Thrown by [loadMoreEpisodes] when set.
  Object? loadMoreFailure;

  /// Waited for by [loadMoreEpisodes] after recording the call.
  Future<void>? loadMoreGate;

  /// What a successful [loadMoreEpisodes] stores (replacing the podcast).
  Podcast? loadedMorePodcast;

  @override
  Future<void> loadMoreEpisodes(Uri feedUrl) async {
    loadMoreCalls.add(feedUrl);
    await loadMoreGate;
    if (loadMoreFailure case final failure?) throw failure;
    final loaded = loadedMorePodcast;
    if (loaded == null) return;
    _byKey[normalizeFeedUrl(feedUrl)] = loaded;
    _changes.add(_snapshot());
  }

  /// `(feed, revision)` of every remote-unsubscribe cleanup asked for.
  final remoteCleanups = <(Uri, int)>[];

  @override
  Future<void> cleanUpRemoteUnsubscribe(Uri feedUrl, int revision) async {
    remoteCleanups.add((feedUrl, revision));
  }

  @override
  Future<RefreshSummary> refreshAll({
    void Function(RefreshProgress progress)? onProgress,
  }) async {
    refreshAllCalls++;
    lastOnProgress = onProgress;
    await refreshGate;
    if (refreshAllError case final error?) throw error;
    return refreshAllResult;
  }

  /// How many times a single feed's refresh problem was watched.
  int watchRefreshProblemCalls = 0;

  @override
  Stream<Set<Uri>> watchLoginUnreadableFeeds() {
    Set<Uri> current() => {
      for (final e in _problems.entries)
        if (e.value == RefreshProblem.loginUnreadable) e.key,
    };
    late final StreamController<Set<Uri>> controller;
    StreamSubscription<Uri>? sub;
    controller = StreamController<Set<Uri>>(
      onListen: () {
        controller.add(current());
        sub = _problemChanges.stream.listen((_) => controller.add(current()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Stream<RefreshProblem?> watchRefreshProblem(Uri feedUrl) {
    watchRefreshProblemCalls++;
    final key = normalizeFeedUrl(feedUrl);
    late final StreamController<RefreshProblem?> controller;
    StreamSubscription<Uri>? sub;
    controller = StreamController<RefreshProblem?>(
      onListen: () {
        controller.add(_problems[key]);
        sub = _problemChanges.stream
            .where((k) => k == key)
            .listen((_) => controller.add(_problems[key]));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }
}
