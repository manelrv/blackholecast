import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../data/feed/feed_fetcher.dart';
import '../domain/opml_feed.dart';
import '../domain/podcast_repository.dart';

enum OpmlImportPhase { preview, importing, done }

enum OpmlEntryStatus {
  /// Not imported (yet): waiting in the preview, queued, or cancelled.
  idle,
  running,
  added,
  failed,
}

/// One podcast of the file, with its choice and its import result.
class OpmlImportEntry {
  OpmlImportEntry({required this.feed, required this.alreadySubscribed})
    : selected = !alreadySubscribed;

  final OpmlFeed feed;

  /// Already in the library when the file was opened; never imported again.
  final bool alreadySubscribed;

  bool selected;
  OpmlEntryStatus status = OpmlEntryStatus.idle;

  /// Why it failed, once [status] is [OpmlEntryStatus.failed].
  FeedFetchErrorKind? errorKind;
}

/// State of an OPML import (S4): the preview selection, then the run through
/// [PodcastRepository.subscribe] with bounded concurrency, then the summary.
///
/// Podcasts are stored as each subscribe completes, so cancelling or leaving
/// the screen keeps what was already imported.
class OpmlImportController extends ChangeNotifier {
  /// [subscribed] holds [normalizeFeedUrl] keys of the current library.
  OpmlImportController({
    required this._repository,
    required List<OpmlFeed> feeds,
    required Set<Uri> subscribed,
    this.concurrency = 4,
  }) : entries = List.unmodifiable([
         for (final feed in feeds)
           OpmlImportEntry(
             feed: feed,
             alreadySubscribed: subscribed.contains(
               normalizeFeedUrl(feed.feedUrl),
             ),
           ),
       ]);

  final PodcastRepository _repository;

  /// Most subscribes in flight at once.
  final int concurrency;

  final List<OpmlImportEntry> entries;

  OpmlImportPhase _phase = OpmlImportPhase.preview;
  OpmlImportPhase get phase => _phase;

  bool _cancelled = false;

  /// The user cancelled the last run.
  bool get cancelled => _cancelled;

  bool _disposed = false;

  /// Entries of the current run.
  List<OpmlImportEntry> _batch = const [];

  int get selectedCount => entries.where((e) => e.selected).length;

  /// Podcasts in the current run.
  int get total => _batch.length;

  /// Podcasts of the current run that succeeded or failed.
  int get finished => _batch
      .where(
        (e) =>
            e.status == OpmlEntryStatus.added ||
            e.status == OpmlEntryStatus.failed,
      )
      .length;

  List<OpmlImportEntry> get added =>
      entries.where((e) => e.status == OpmlEntryStatus.added).toList();

  List<OpmlImportEntry> get failed =>
      entries.where((e) => e.status == OpmlEntryStatus.failed).toList();

  List<OpmlImportEntry> get alreadySubscribed =>
      entries.where((e) => e.alreadySubscribed).toList();

  /// Selected podcasts a cancelled run did not get to.
  List<OpmlImportEntry> get notImported => _batch
      .where((e) => e.status == OpmlEntryStatus.idle)
      .toList(growable: false);

  /// Selects or unselects one podcast; subscribed ones stay unselected.
  void setSelected(int index, bool selected) {
    final entry = entries[index];
    if (_phase != OpmlImportPhase.preview || entry.alreadySubscribed) return;
    if (entry.selected == selected) return;
    entry.selected = selected;
    notifyListeners();
  }

  void selectAll() => _selectEvery(true);

  void selectNone() => _selectEvery(false);

  void _selectEvery(bool selected) {
    if (_phase != OpmlImportPhase.preview) return;
    for (final entry in entries) {
      entry.selected = selected && !entry.alreadySubscribed;
    }
    notifyListeners();
  }

  /// Imports the selected podcasts; completes when the run ends. Does
  /// nothing when nothing is selected or a run is in progress.
  Future<void> start() => _run([
    for (final e in entries)
      if (e.selected && e.status == OpmlEntryStatus.idle) e,
  ]);

  /// Runs the failed podcasts again.
  Future<void> retryFailed() => _run(failed);

  /// Stops starting new subscribes; those in flight still finish.
  void cancel() {
    if (_phase != OpmlImportPhase.importing) return;
    _cancelled = true;
  }

  Future<void> _run(List<OpmlImportEntry> batch) async {
    if (batch.isEmpty || _phase == OpmlImportPhase.importing) return;
    for (final entry in batch) {
      entry.status = OpmlEntryStatus.idle;
      entry.errorKind = null;
    }
    _batch = batch;
    _cancelled = false;
    _phase = OpmlImportPhase.importing;
    notifyListeners();

    final queue = Queue<OpmlImportEntry>.of(batch);
    Future<void> worker() async {
      while (!_cancelled && !_disposed && queue.isNotEmpty) {
        await _import(queue.removeFirst());
      }
    }

    await Future.wait([
      for (var i = 0; i < concurrency && i < batch.length; i++) worker(),
    ]);
    _phase = OpmlImportPhase.done;
    notifyListeners();
  }

  Future<void> _import(OpmlImportEntry entry) async {
    entry.status = OpmlEntryStatus.running;
    notifyListeners();
    try {
      await _repository.subscribe(entry.feed.feedUrl);
      entry.status = OpmlEntryStatus.added;
    } on FeedFetchException catch (e) {
      entry.status = OpmlEntryStatus.failed;
      entry.errorKind = e.kind;
    } catch (_) {
      entry.status = OpmlEntryStatus.failed;
      entry.errorKind = FeedFetchErrorKind.network;
    }
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
