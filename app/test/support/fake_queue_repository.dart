import 'dart:async';

import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/queue_repository.dart';

/// In-memory [QueueRepository] for widget and player tests.
///
/// Same ordering rules as the real one (no duplicates, re-adding moves, no
/// stamping needed); [writes] records every call that changed the queue.
class FakeQueueRepository implements QueueRepository {
  FakeQueueRepository([Iterable<(Podcast, Episode)> initial = const []]) {
    for (final (podcast, episode) in initial) {
      _entries.add(_entry(podcast, episode));
    }
  }

  final _entries = <QueueEntry>[];
  final _changes = StreamController<List<QueueEntry>>.broadcast();

  /// Names of the calls that changed the queue, in order.
  final writes = <String>[];

  List<QueueEntry> get current => List.unmodifiable(_entries);

  /// Completes a write only after [gate] completes, to test races.
  Future<void>? gate;

  /// Thrown by every write while set.
  Object? error;

  /// Thrown by [playNext] only, while set.
  Object? playNextError;

  Future<void> _enter() async {
    await gate;
    final failure = error;
    if (failure != null) throw failure;
  }

  QueueEntry _entry(Podcast podcast, Episode episode) => QueueEntry(
    podcast: Podcast(
      feedUrl: normalizeFeedUrl(podcast.feedUrl),
      title: podcast.title,
      author: podcast.author,
      imageUrl: podcast.imageUrl,
      type: podcast.type,
    ),
    episode: episode,
  );

  void _notify(String write) {
    writes.add(write);
    _changes.add(current);
  }

  @override
  Stream<List<QueueEntry>> watch() {
    late final StreamController<List<QueueEntry>> controller;
    StreamSubscription<List<QueueEntry>>? sub;
    controller = StreamController<List<QueueEntry>>(
      onListen: () {
        controller.add(current);
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  void _removeExisting(Podcast podcast, Episode episode) =>
      _entries.removeWhere((e) => e.isFor(podcast, episode));

  @override
  Future<void> playNext(Podcast podcast, Episode episode) async {
    await _enter();
    final failure = playNextError;
    if (failure != null) throw failure;
    _removeExisting(podcast, episode);
    _entries.insert(0, _entry(podcast, episode));
    _notify('playNext');
  }

  @override
  Future<void> addLast(Podcast podcast, Episode episode) async {
    await _enter();
    _removeExisting(podcast, episode);
    _entries.add(_entry(podcast, episode));
    _notify('addLast');
  }

  @override
  Future<void> move(int oldIndex, int newIndex) async {
    await _enter();
    RangeError.checkValidIndex(oldIndex, _entries, 'oldIndex');
    RangeError.checkValidIndex(newIndex, _entries, 'newIndex');
    if (oldIndex == newIndex) return;
    _entries.insert(newIndex, _entries.removeAt(oldIndex));
    _notify('move');
  }

  @override
  Future<void> remove(Podcast podcast, Episode episode) async {
    await _enter();
    final before = _entries.length;
    _removeExisting(podcast, episode);
    if (_entries.length != before) _notify('remove');
  }

  @override
  Future<void> clear() async {
    await _enter();
    if (_entries.isEmpty) return;
    _entries.clear();
    _notify('clear');
  }

  @override
  Future<QueueEntry?> takeFirst() async {
    await _enter();
    if (_entries.isEmpty) return null;
    final first = _entries.removeAt(0);
    _notify('takeFirst');
    return first;
  }
}
