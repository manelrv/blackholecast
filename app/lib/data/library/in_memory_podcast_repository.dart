import 'dart:async';

import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../feed/feed_fetcher.dart';

/// Subscriptions kept in memory: lost when the app closes, until the local
/// database arrives. Credentials are never stored.
class InMemoryPodcastRepository implements PodcastRepository {
  InMemoryPodcastRepository(this._fetcher);

  final FeedFetcher _fetcher;
  final _byKey = <Uri, Podcast>{};
  final _changes = StreamController<List<Podcast>>.broadcast();

  List<Podcast> _snapshot() {
    final list = _byKey.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return List.unmodifiable(list);
  }

  @override
  Stream<List<Podcast>> watchSubscriptions() {
    late final StreamController<List<Podcast>> controller;
    StreamSubscription<List<Podcast>>? changes;
    controller = StreamController<List<Podcast>>(
      onListen: () {
        controller.add(_snapshot());
        changes = _changes.stream.listen(controller.add);
      },
      onCancel: () => changes?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<Podcast> subscribe(Uri feedUrl, {FeedCredentials? credentials}) async {
    final result = await _fetcher.fetch(feedUrl, credentials: credentials);
    final podcast = switch (result) {
      FeedUpdated(:final podcast) => podcast,
      // No validators are sent, so a 304 would be a server bug.
      FeedNotModified() => throw const FeedFetchException(
        FeedFetchErrorKind.httpStatus,
        'unexpected 304 without validators',
        statusCode: 304,
      ),
    };
    _byKey[normalizeFeedUrl(feedUrl)] = podcast;
    _changes.add(_snapshot());
    return podcast;
  }

  @override
  Future<void> unsubscribe(Uri feedUrl) async {
    if (_byKey.remove(normalizeFeedUrl(feedUrl)) != null) {
      _changes.add(_snapshot());
    }
  }
}
