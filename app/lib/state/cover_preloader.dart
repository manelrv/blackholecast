import 'dart:async';

import '../data/images/cover_cache_manager.dart';

/// Fills the cover cache ahead of the screens (S6): after a foreground feed
/// refresh the app fetches the thumbnails of the subscribed podcasts that are
/// not cached yet, on any network (user decision). Episode images are never
/// preloaded. Failures are dropped silently: the screen that needs the cover
/// loads it itself.
class CoverPreloader {
  CoverPreloader(this._cache, {this.concurrency = 4});

  final CoverCacheManager _cache;

  /// Downloads running at once.
  final int concurrency;

  /// The preload in progress: a refresh while it runs starts no other one,
  /// so downloads never exceed [concurrency]; the next refresh catches up.
  Future<void>? _running;

  /// Fetches the thumbnails of [covers] that are missing from the cache.
  /// Never throws. While a preload runs, another call only waits for it.
  Future<void> preload(Iterable<Uri?> covers) {
    final running = _running;
    if (running != null) return running;
    final run = _preload(covers).whenComplete(() => _running = null);
    return _running = run;
  }

  Future<void> _preload(Iterable<Uri?> covers) async {
    final pending = <String>{
      for (final cover in covers)
        if (cover != null &&
            (cover.scheme == 'http' || cover.scheme == 'https'))
          cover.toString(),
    }.toList();
    var next = 0;
    Future<void> worker() async {
      while (next < pending.length) {
        final url = pending[next++];
        try {
          if (!await _cache.isCached(url)) await _cache.fetchThumbnail(url);
        } catch (_) {
          // A cover that cannot be fetched now loads when a screen asks.
        }
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
  }
}
