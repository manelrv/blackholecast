import 'dart:async';

import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [HistoryRepository] for widget and recorder tests: same ordering
/// rules as the real one (one entry per episode, last listen first, removed
/// entries hidden), records every call.
class FakeHistoryRepository implements HistoryRepository {
  FakeHistoryRepository([Iterable<HistoryEntry> initial = const []]) {
    for (final e in initial) {
      _entries[(normalizeFeedUrl(e.feedUrl), e.guid)] = e;
    }
  }

  final _entries = <(Uri, String), HistoryEntry>{};
  final _changes = StreamController<List<HistoryEntry>>.broadcast();

  /// `(podcast, episode, duration)` of every [record] call, in order.
  final recorded = <(Podcast, Episode, Duration?)>[];
  final removed = <(Uri, String)>[];
  var clearCalls = 0;

  /// Thrown by [record] while set.
  Object? recordError;

  /// Moves the clock of [record] forward on every call.
  DateTime now = DateTime.utc(2026, 5, 1, 8);

  List<HistoryEntry> get current {
    final list = _entries.values.toList()
      ..sort((a, b) => b.listenedAt.compareTo(a.listenedAt));
    return List.unmodifiable(list);
  }

  @override
  Stream<List<HistoryEntry>> watch() {
    late final StreamController<List<HistoryEntry>> controller;
    StreamSubscription<List<HistoryEntry>>? sub;
    controller = StreamController<List<HistoryEntry>>(
      onListen: () {
        controller.add(current);
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> record(
    Podcast podcast,
    Episode episode, {
    Duration? duration,
  }) async {
    final failure = recordError;
    if (failure != null) throw failure;
    recorded.add((podcast, episode, duration));
    final feed = normalizeFeedUrl(podcast.feedUrl);
    now = now.add(const Duration(minutes: 1));
    _entries[(feed, episode.guid)] = HistoryEntry(
      feedUrl: feed,
      guid: episode.guid,
      listenedAt: now,
      episodeTitle: episode.title,
      podcastTitle: podcast.title,
      enclosureUrl: episode.enclosure.url,
      imageUrl: episode.imageUrl ?? podcast.imageUrl,
      duration: episode.duration ?? duration,
      publishedAt: episode.publishedAt,
    );
    _changes.add(current);
  }

  /// Adds an entry as if it had been listened to at [at].
  void add(HistoryEntry entry) {
    _entries[(normalizeFeedUrl(entry.feedUrl), entry.guid)] = entry;
    _changes.add(current);
  }

  @override
  Future<void> remove(Uri feedUrl, String guid) async {
    removed.add((feedUrl, guid));
    if (_entries.remove((normalizeFeedUrl(feedUrl), guid)) != null) {
      _changes.add(current);
    }
  }

  @override
  Future<int> clear() async {
    clearCalls++;
    final count = _entries.length;
    _entries.clear();
    _changes.add(current);
    return count;
  }
}
