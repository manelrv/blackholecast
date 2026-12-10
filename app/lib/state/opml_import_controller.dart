import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../data/feed/feed_fetcher.dart';
import '../domain/episode_state_repository.dart';
import '../domain/opml_feed.dart';
import '../domain/podcast.dart' show Podcast;
import '../domain/podcast_repository.dart';
import 'cover_preloader.dart';

enum OpmlImportPhase { preview, importing, done }

enum OpmlEntryStatus {
  /// Not imported (yet): waiting in the preview, queued, or cancelled.
  idle,
  running,
  added,
  failed,
}

/// Where the listener starts in the podcasts an import adds (S3).
enum OpmlStartPoint {
  /// Like a newly followed podcast: every episode unplayed.
  allUnplayed,

  /// Every episode published up to the import moment is marked played; only
  /// later ones stay unplayed.
  onlyNew,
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

  /// Whether a retry can fix the failure ([FeedFetchException.retryable]).
  bool retryable = false;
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
    this._states,
    this._coverPreloader,
    this._resolveFeed,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       entries = List.unmodifiable([
         for (final feed in feeds)
           OpmlImportEntry(
             feed: feed,
             alreadySubscribed: subscribed.contains(
               normalizeFeedUrl(feed.feedUrl),
             ),
           ),
       ]);

  final PodcastRepository _repository;

  /// Where [OpmlStartPoint.onlyNew] writes the played marks.
  final EpisodeStateRepository? _states;
  final DateTime Function() _clock;

  /// Fills the cover cache with the podcasts a run adds (S6), so Library does
  /// not load 100+ covers while the user scrolls it.
  final CoverPreloader? _coverPreloader;

  /// Maps an outline's feed URL to the one to subscribe (iVoox mirrors to the
  /// show's real feed, S6); null keeps the URL. Must not throw. Runs inside
  /// the bounded workers, so its requests are as concurrent as the subscribes.
  final Future<Uri> Function(Uri feedUrl)? _resolveFeed;

  /// Covers of the podcasts the current run added.
  final List<Uri?> _addedCovers = [];

  OpmlStartPoint _startPoint = OpmlStartPoint.allUnplayed;

  /// With [OpmlStartPoint.onlyNew]: the import moment, taken when [start] is
  /// called and kept for retries.
  DateTime? _cutoff;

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

  /// Selected podcasts the import would add (not already followed): the
  /// start point only matters when this is above zero.
  int get selectedNewCount =>
      entries.where((e) => e.selected && !e.alreadySubscribed).length;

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

  /// The failed podcasts a retry can fix.
  List<OpmlImportEntry> get retryable =>
      failed.where((e) => e.retryable).toList();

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
  ///
  /// With [OpmlStartPoint.onlyNew], each podcast this run adds has its
  /// episodes published up to the moment of this call marked played as soon
  /// as it is stored (see [_import]); podcasts that were already followed are
  /// never imported, so their episode states are never touched. A retry
  /// ([retryFailed]) keeps the choice and the cutoff.
  Future<void> start({OpmlStartPoint startPoint = OpmlStartPoint.allUnplayed}) {
    final batch = [
      for (final e in entries)
        if (e.selected && e.status == OpmlEntryStatus.idle) e,
    ];
    if (batch.isEmpty || _phase == OpmlImportPhase.importing) {
      return Future.value();
    }
    _startPoint = startPoint;
    _cutoff = startPoint == OpmlStartPoint.onlyNew ? _clock().toUtc() : null;
    return _run(batch);
  }

  /// Runs the retryable failed podcasts again; the others would fail the
  /// same way.
  Future<void> retryFailed() => _run(retryable);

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
      entry.retryable = false;
    }
    _batch = batch;
    _addedCovers.clear();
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
    // Not awaited: the summary does not wait for the covers. Nothing added
    // (a cancel before the first subscribe finished, or all failed) means
    // nothing to preload. The preloader never throws.
    if (_addedCovers.isNotEmpty) {
      unawaited(_coverPreloader?.preload(List.of(_addedCovers)));
    }
  }

  Future<void> _import(OpmlImportEntry entry) async {
    entry.status = OpmlEntryStatus.running;
    notifyListeners();
    try {
      final resolve = _resolveFeed;
      final podcast = await _repository.subscribe(
        resolve == null
            ? entry.feed.feedUrl
            : await resolve(entry.feed.feedUrl),
      );
      entry.status = OpmlEntryStatus.added;
      _addedCovers.add(podcast.imageUrl);
      await _markEarlierPlayed(podcast);
    } on FeedFetchException catch (e) {
      entry.status = OpmlEntryStatus.failed;
      entry.errorKind = e.kind;
      entry.retryable = e.retryable;
    } catch (_) {
      entry.status = OpmlEntryStatus.failed;
      entry.errorKind = FeedFetchErrorKind.network;
      entry.retryable = true;
    }
    notifyListeners();
  }

  /// [OpmlStartPoint.onlyNew]: subscribe stores the feed's episodes before it
  /// returns, so the cutoff applies right here and no later refresh can
  /// race it. An episode with no date counts as earlier (it is in the feed
  /// now); one dated after the cutoff (scheduled) stays unplayed. An episode
  /// that already has stored state (a re-followed podcast) keeps it. Best
  /// effort: the podcast is already added, so a failed write must not turn
  /// it into a failed import.
  Future<void> _markEarlierPlayed(Podcast podcast) async {
    final cutoff = _cutoff;
    final states = _states;
    if (_startPoint != OpmlStartPoint.onlyNew ||
        cutoff == null ||
        states == null) {
      return;
    }
    try {
      await states.markPlayedMany(podcast.feedUrl, [
        for (final e in podcast.episodes)
          if (e.publishedAt == null || !e.publishedAt!.isAfter(cutoff)) e.guid,
      ], onlyUntouched: true);
    } catch (_) {}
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
