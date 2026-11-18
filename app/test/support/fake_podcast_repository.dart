import 'dart:async';

import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

class SubscribeCall {
  SubscribeCall(this.feedUrl, this.credentials);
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
  Future<void>? gate;

  List<Podcast> _snapshot() {
    final list = _byKey.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return list;
  }

  @override
  Stream<List<Podcast>> watchSubscriptions() {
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
  Future<Podcast> subscribe(Uri feedUrl, {FeedCredentials? credentials}) async {
    subscribeCalls.add(SubscribeCall(feedUrl, credentials));
    await gate;
    final failure = error;
    if (failure != null) throw failure;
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
}
