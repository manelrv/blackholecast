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
/// files to [EpisodeTranscripts.saveForDownload] (each on its own: a failure
/// of one never stops the other). That covers downloads that finished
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
  Future<void> _tail = Future.value();
  var _disposed = false;

  /// Completes when every queued save is done.
  Future<void> get idle async {
    while (true) {
      final tail = _tail;
      await tail;
      if (identical(tail, _tail)) return;
    }
  }

  void start() {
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
      _tail = _tail.then((_) => _save(fresh)).catchError((Object _) {});
    }, onError: (Object _) {});
  }

  Future<void> _save(List<EpisodeDownload> downloads) async {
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
      if (episode.chapters != null) {
        try {
          await _chapters.saveForDownload(podcast.feedUrl, episode);
        } catch (_) {
          // Chapters are optional.
        }
      }
      final transcripts = _transcripts;
      if (transcripts != null && episode.transcripts.isNotEmpty) {
        try {
          await transcripts.saveForDownload(podcast.feedUrl, episode);
        } catch (_) {
          // Transcripts are optional.
        }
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
