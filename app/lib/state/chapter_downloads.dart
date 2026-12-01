import 'dart:async';

import '../domain/chapter.dart';
import '../domain/download.dart';
import '../domain/download_manager.dart';
import '../domain/podcast.dart';
import '../domain/podcast_repository.dart';
import '../domain/transcript.dart';

/// Saves the chapters file (S8) and the transcript (S14) of an episode next
/// to its download, for offline use.
///
/// Watches the downloads: every download that is `downloaded` (once per
/// attempt) whose episode has `podcast:chapters` is handed to
/// [EpisodeChapters.saveForDownload], and one that lists `podcast:transcript`
/// files to [EpisodeTranscripts.saveForDownload] (each on its own queue: a failure or a
/// slow fetch of one never stops or delays the other). That covers downloads that finished
/// while the app was open and, at start, the ones that finished while it was
/// closed or whose file could not be fetched then (they are tried again once
/// per app run). It never touches the download itself: a failure only means
/// the chapters are not available offline.
class ChapterDownloads {
  ChapterDownloads({
    required this._downloads,
    required this._podcasts,
    required this._chapters,
    this._transcripts,
  });

  final DownloadManager _downloads;
  final PodcastRepository _podcasts;
  final EpisodeChapters _chapters;
  final EpisodeTranscripts? _transcripts;

  StreamSubscription<List<EpisodeDownload>>? _sub;
  final _handled = <String>{};
  Future<void> _chaptersTail = Future.value();
  Future<void> _transcriptsTail = Future.value();
  var _disposed = false;

  /// Completes when every queued save is done.
  Future<void> get idle async {
    while (true) {
      final chapters = _chaptersTail;
      final transcripts = _transcriptsTail;
      await Future.wait([chapters, transcripts]);
      if (identical(chapters, _chaptersTail) &&
          identical(transcripts, _transcriptsTail)) {
        return;
      }
    }
  }

  void start() {
    // First on the transcripts queue: generated transcripts that earlier
    // versions saved beside a download are moved to their own store, and the
    // kept ones are indexed, before anything else reads those files.
    if (_sub == null && _transcripts != null) {
      _transcriptsTail = _transcriptsTail
          .then((_) => _transcripts.syncGenerated())
          .catchError((Object _) {});
    }
    _sub ??= _downloads.watchAll().listen((downloads) {
      final fresh = [
        for (final d in downloads)
          if (d.status == DownloadStatus.downloaded &&
              _handled.add(
                '${normalizeFeedUrl(d.feedUrl)}\u0000${d.guid}\u0000'
                '${d.attemptId}',
              ))
            d,
      ];
      if (fresh.isEmpty) return;
      // Two queues: a slow transcript (up to 5 MiB, 15 s) never holds back the
      // chapters of the downloads behind it.
      _chaptersTail = _chaptersTail
          .then((_) => _save(fresh, transcripts: false))
          .catchError((Object _) {});
      if (_transcripts != null) {
        _transcriptsTail = _transcriptsTail
            .then((_) => _save(fresh, transcripts: true))
            .catchError((Object _) {});
      }
    }, onError: (Object _) {});
  }

  Future<void> _save(
    List<EpisodeDownload> downloads, {
    required bool transcripts,
  }) async {
    if (_disposed) return;
    final List<Podcast> subscriptions;
    try {
      subscriptions = await _podcasts.watchSubscriptions().first;
    } catch (_) {
      return;
    }
    final byFeed = {
      for (final p in subscriptions) normalizeFeedUrl(p.feedUrl): p,
    };
    for (final d in downloads) {
      if (_disposed) return;
      final podcast = byFeed[normalizeFeedUrl(d.feedUrl)];
      final episode = podcast?.episodes
          .where((e) => e.guid == d.guid)
          .firstOrNull;
      if (podcast == null || episode == null) continue;
      try {
        if (transcripts) {
          if (episode.transcripts.isNotEmpty) {
            await _transcripts!.saveForDownload(podcast.feedUrl, episode);
          }
        } else if (episode.chapters != null) {
          await _chapters.saveForDownload(podcast.feedUrl, episode);
        }
      } catch (_) {
        // Both are optional.
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _sub?.cancel();
    _sub = null;
    await idle;
  }
}
