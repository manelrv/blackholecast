import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../domain/auto_downloader.dart';
import '../../domain/download.dart';
import '../../domain/download_manager.dart';
import '../../domain/episode_state_repository.dart' show EpisodeRef;
import '../../domain/podcast_download_settings.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../database/app_database.dart';
import '../database/row_mapping.dart';
import '../database/smart_list_automation_data.dart';

/// [AutoDownloader] on the device database, over a [DownloadManager].
///
/// This class only decides what to ask for; the guarantees live in the
/// manager, which decides each request in one transaction
/// ([DownloadManager.enqueue] with `auto`, [DownloadManager.deleteAutomatically]
/// with a [DeletionReason]) and never deletes what the player holds.
///
/// A pass looks at each subscribed podcast with auto-download on. Its
/// candidates are the episodes first seen at or after the podcast's
/// `enabled_at` (nothing retroactive) that have no row in
/// `auto_download_decisions`. A candidate that is played, already has a
/// download or is older than [autoDownloadWindow] is skipped for good (a
/// decision row); one published in the future waits. Of the rest the newest
/// `keep_limit` are requested (`auto: true`, Wi-Fi only) and the others are
/// skipped for good. The manager writes the decision of an accepted request
/// together with its download row, so an episode is never replayed after a
/// deletion, a later failure, a cancel or leaving and returning to the feed;
/// a request that failed or was refused (settings changed, played, app in
/// the background, podcast gone) leaves no decision and is tried again by the
/// next pass. A pass that finds the app in the background stops.
///
/// The keep limit: when the set of automatic downloads changes and when a
/// keep limit changes, the podcasts that have more automatic downloads than
/// their limit get `keepLimit` deletion requests; the manager picks the ones
/// beyond the limit it reads at that moment (oldest published first). Manual
/// downloads never count; turning auto-download off deletes nothing.
class DriftAutoDownloader implements AutoDownloader {
  DriftAutoDownloader(
    this._db,
    this._downloads, {
    DateTime Function()? clock,
    bool Function()? isForeground,
  }) : _clock = clock ?? DateTime.now,
       _isForeground = isForeground ?? (() => true) {
    _downloadsSub = _downloads.watchAll().listen(
      _onDownloads,
      onError: (Object _) {},
    );
    _limitsSub = _db
        .select(_db.podcastDownloadSettings)
        .watch()
        .listen(_onSettings, onError: (Object _) {});
    _listsSub = _db
        .select(_db.smartLists)
        .watch()
        .listen(_onLists, onError: (Object _) {});
    _archiveSub = _db
        .select(_db.episodeArchive)
        .watch()
        .listen((_) => _onArchive(), onError: (Object _) {});
  }

  final AppDatabase _db;
  final DownloadManager _downloads;
  final DateTime Function() _clock;
  final bool Function() _isForeground;
  late final StreamSubscription<List<EpisodeDownload>> _downloadsSub;
  late final StreamSubscription<List<PodcastDownloadSettingsRow>> _limitsSub;
  late final StreamSubscription<List<SmartListRow>> _listsSub;
  late final StreamSubscription<List<EpisodeArchiveRow>> _archiveSub;
  String? _listSignature;

  var _disposed = false;
  Future<void>? _running;
  var _again = false;

  /// Serializes pruning passes.
  Future<void> _pruneTail = Future.value();
  String? _autoSignature;
  String? _limitSignature;

  /// Completes when the running pass and the pruning in flight are done.
  @visibleForTesting
  Future<void> get idle async {
    while (true) {
      final running = _running;
      final tail = _pruneTail;
      await running;
      await tail;
      if (identical(running, _running) && identical(tail, _pruneTail)) return;
    }
  }

  @override
  Future<void> run() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final future = _loop();
    _running = future;
    unawaited(
      future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(_running, future)) _running = null;
      }),
    );
    return future;
  }

  Future<void> _loop() async {
    do {
      _again = false;
      if (_disposed || !_isForeground()) return;
      await _pass();
      if (_disposed || !_isForeground()) return;
      await _listPass();
    } while (_again);
    // What changed (a list, the archive, a refresh) may have moved episodes
    // out of a list: its downloads are looked at again.
    _schedulePrune();
  }

  // --- finding new episodes ---

  Future<void> _pass() async {
    final List<PodcastDownloadSettingsRow> enabled;
    try {
      enabled = await (_db.select(
        _db.podcastDownloadSettings,
      )..where((s) => s.autoDownload.equals(true))).get();
    } catch (_) {
      return;
    }
    for (final settings in enabled) {
      // Backgrounded: leave the rest for the next resume.
      if (_disposed || !_isForeground()) return;
      try {
        await _passFor(settings);
      } catch (_) {
        // One podcast's problem must not stop the others; what it did not
        // decide is looked at again by the next pass.
      }
    }
  }

  Future<void> _passFor(PodcastDownloadSettingsRow settings) async {
    final feed = settings.feedUrl;
    final feedUri = Uri.parse(feed);
    final enabledAt = settings.enabledAt;
    if (enabledAt == null) return;
    final podcast = await (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(feed))).getSingleOrNull();
    if (podcast == null || podcast.removed) return;
    final now = _clock().toUtc();
    final fresh =
        await (_db.select(_db.episodes)..where(
              (e) =>
                  e.feedUrl.equals(feed) &
                  e.firstSeenAt.isBiggerOrEqualValue(enabledAt.toUtc()),
            ))
            .get();
    final decided = {
      for (final d in await (_db.select(
        _db.autoDownloadDecisions,
      )..where((d) => d.feedUrl.equals(feed))).get())
        d.guid,
    };
    final undecided = [
      for (final e in fresh)
        if (!decided.contains(e.guid)) e,
    ];
    if (undecided.isEmpty) return;
    // Played and archived episodes are never auto-downloaded.
    final played = {
      for (final s in await (_db.select(
        _db.episodeStates,
      )..where((s) => s.feedUrl.equals(feed) & s.played.equals(true))).get())
        s.guid,
      for (final a in await (_db.select(
        _db.episodeArchive,
      )..where((a) => a.feedUrl.equals(feed) & a.archived.equals(true))).get())
        a.guid,
    };
    final downloaded = (await _downloads.watchPodcast(feedUri).first).keys
        .toSet();
    final earliest = now.subtract(autoDownloadWindow);
    final candidates = <EpisodeRow>[];
    final skipped = <String>[];
    for (final e in undecided) {
      final date = _dateOf(e);
      if (played.contains(e.guid) ||
          downloaded.contains(e.guid) ||
          date.isBefore(earliest)) {
        skipped.add(e.guid);
      } else if (!date.isAfter(now)) {
        candidates.add(e);
      }
    }
    candidates.sort((a, b) {
      final byDate = _dateOf(b).compareTo(_dateOf(a));
      return byDate != 0 ? byDate : a.guid.compareTo(b.guid);
    });
    final limit = _limitOf(settings.keepLimit);
    skipped.addAll([for (final e in candidates.skip(limit)) e.guid]);
    await _decide(feed, skipped, now);
    final podcastDomain = podcastFromRow(podcast, const []);
    for (final e in candidates.take(limit)) {
      if (_disposed || !_isForeground()) return;
      try {
        // The manager accepts it, or not, and writes the decision together
        // with the download row in one transaction.
        await _downloads.enqueue(
          podcastDomain,
          episodeFromRow(e),
          auto: true,
          guard: AutoEnqueueGuard(
            generation: settings.generation,
            isForeground: _isForeground,
          ),
        );
      } catch (_) {
        continue; // Nothing was decided: the next pass tries it again.
      }
    }
  }

  // --- smart lists ---

  /// For each list with auto-download on: requests the downloads of the first
  /// `keep` unplayed, non-archived episodes of the list that have no download
  /// row of any state and no decision (decided once: an episode the user
  /// deleted has its decision, so it is not requested again). The manager
  /// accepts each request in one transaction (Wi-Fi only, foreground only,
  /// the episode still in the list's picks) and writes the decision and the
  /// list marker with the download row.
  Future<void> _listPass() async {
    final SmartListAutomationData data;
    final Set<String> taken;
    try {
      data = await loadSmartListAutomationData(
        _db,
        onlyIf: (l) => l.definition.autoDownload,
      );
      if (data.lists.isEmpty) return;
      taken = {
        for (final d in await _db.select(_db.downloads).get())
          '${d.feedUrl}\n${d.guid}',
        for (final d in await _db.select(_db.autoDownloadDecisions).get())
          '${d.feedUrl}\n${d.guid}',
      };
    } catch (_) {
      return;
    }
    final now = _clock().toUtc();
    for (final list in data.lists) {
      for (final item in data.picks(list, now)) {
        if (_disposed || !_isForeground()) return;
        final feed = normalizeFeedUrl(item.podcast.feedUrl).toString();
        if (!taken.add('$feed\n${item.episode.guid}')) continue;
        try {
          await _downloads.enqueue(
            item.podcast,
            item.episode,
            auto: true,
            guard: AutoEnqueueGuard.smartList(
              smartListId: list.id,
              isForeground: _isForeground,
            ),
          );
        } catch (_) {
          continue; // Nothing was decided: the next pass tries it again.
        }
      }
    }
  }

  Future<void> _decide(String feed, List<String> guids, DateTime now) async {
    if (guids.isEmpty) return;
    await _db.batch(
      (b) => b.insertAll(_db.autoDownloadDecisions, [
        for (final guid in guids)
          AutoDownloadDecisionsCompanion.insert(
            feedUrl: feed,
            guid: guid,
            decidedAt: now,
          ),
      ], mode: InsertMode.insertOrIgnore),
    );
  }

  /// When the episode came out: its published date, else when it was first
  /// seen.
  static DateTime _dateOf(EpisodeRow e) =>
      (e.publishedAt ?? e.firstSeenAt!).toUtc();

  static int _limitOf(int stored) =>
      keepLimitOptions.contains(stored) ? stored : defaultKeepLimit;

  // --- keep limit ---

  void _onDownloads(List<EpisodeDownload> all) {
    // Progress changes do not change which automatic downloads exist.
    final signature = ([
      for (final d in all)
        if (d.auto) '${d.feedUrl}\u0000${d.guid}\u0000${d.status.name}',
    ]..sort()).join('\n');
    if (signature == _autoSignature) return;
    _autoSignature = signature;
    _schedulePrune();
  }

  void _onSettings(List<PodcastDownloadSettingsRow> rows) {
    final signature = ([
      for (final r in rows) '${r.feedUrl}\u0000${r.keepLimit}',
    ]..sort()).join('\n');
    if (signature == _limitSignature) return;
    _limitSignature = signature;
    _schedulePrune();
  }

  void _onLists(List<SmartListRow> rows) {
    final signature = ([
      for (final r in rows)
        '${r.id}\u0000${r.removed}\u0000${r.definitionJson}',
    ]..sort()).join('\n');
    final first = _listSignature == null;
    if (signature == _listSignature) return;
    _listSignature = signature;
    // The first emission is the state at start-up: the app's own run covers
    // it. A later change is a definition that changed (or a list that came
    // by sync): look again at once.
    if (first) return;
    unawaited(run().then<void>((_) {}, onError: (Object _) {}));
  }

  void _onArchive() => _schedulePrune();

  void _schedulePrune() {
    if (_disposed) return;
    _pruneTail = _pruneTail.then((_) => _prune()).catchError((Object _) {});
  }

  /// Asks for the deletion of every automatic download of the podcasts that
  /// have more of them than their keep limit; the manager picks, in its
  /// transaction, the ones beyond the limit it reads then.
  Future<void> _prune() async {
    if (_disposed) return;
    final byFeed = <Uri, List<EpisodeDownload>>{};
    for (final d in await _downloads.watchAll().first) {
      if (d.auto) (byFeed[normalizeFeedUrl(d.feedUrl)] ??= []).add(d);
    }
    for (final group in byFeed.entries) {
      final row =
          await (_db.select(_db.podcastDownloadSettings)
                ..where((s) => s.feedUrl.equals(group.key.toString())))
              .getSingleOrNull();
      if (group.value.length <= _limitOf(row?.keepLimit ?? defaultKeepLimit)) {
        continue;
      }
      for (final d in group.value) {
        if (_disposed) return;
        await _downloads.deleteAutomatically(
          d.feedUrl,
          d.guid,
          attemptId: d.attemptId,
          reason: DeletionReason.keepLimit,
        );
      }
    }
    // Downloads made for a smart list that it no longer keeps.
    final marked = {
      for (final s in await (_db.select(
        _db.settings,
      )..where((s) => s.key.like('list_download\n%'))).get())
        s.key,
    };
    if (marked.isEmpty) return;
    // The manager decides again in its transaction; this only spares it the
    // downloads a list still keeps.
    final kept = (await loadSmartListAutomationData(
      _db,
      onlyIf: (l) => l.definition.autoDownload,
    )).keptRefs(_clock().toUtc());
    for (final d in await _downloads.watchAll().first) {
      if (_disposed) return;
      if (!d.auto || kept.contains(EpisodeRef(d.feedUrl, d.guid))) continue;
      final key = 'list_download\n${normalizeFeedUrl(d.feedUrl)}\n${d.guid}';
      if (!marked.contains(key)) continue;
      await _downloads.deleteAutomatically(
        d.feedUrl,
        d.guid,
        attemptId: d.attemptId,
        reason: DeletionReason.listCleanup,
      );
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _downloadsSub.cancel();
    await _limitsSub.cancel();
    await _listsSub.cancel();
    await _archiveSub.cancel();
    await idle;
  }
}
