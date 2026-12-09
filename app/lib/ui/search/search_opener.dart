import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';
import '../../domain/search_service.dart';
import '../../state/providers.dart';
import '../episode/episode_detail_screen.dart';
import '../podcast/podcast_preview_screen.dart';
import '../podcast/podcast_screen.dart';

/// What a tap on a search result does, for the Search screen and the desktop
/// panel alike: each opens its screen on the navigator [navigator] gives
/// (the screen's own, or the current destination's under the panel), and
/// remembers the query as a recent search.
class SearchOpener {
  SearchOpener(this._ref, this._navigator);

  final WidgetRef _ref;
  final NavigatorState? Function() _navigator;

  /// Remembers [query] (never a URL: the repository refuses those); a storage
  /// failure is not worth showing.
  void remember(String query) {
    unawaited(
      _ref
          .read(recentSearchesRepositoryProvider)
          .add(query)
          .catchError((Object _) {}),
    );
  }

  List<Podcast> get _subscribed =>
      _ref.read(subscriptionsProvider).value ?? const <Podcast>[];

  /// The stored podcast (with its episodes) with [feedUrl], else [fallback].
  Podcast _stored(Uri feedUrl, Podcast fallback) {
    final feed = normalizeFeedUrl(feedUrl);
    for (final p in _subscribed) {
      if (normalizeFeedUrl(p.feedUrl) == feed) return p;
    }
    return fallback;
  }

  /// Opens a podcast the listener follows.
  void podcast(Podcast podcast, {required String query}) {
    remember(query);
    unawaited(
      _navigator()?.push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
    );
  }

  /// Opens the detail of an episode.
  void episode(EpisodeHit hit, {required String query}) {
    remember(query);
    final podcast = _stored(hit.podcast.feedUrl, hit.podcast);
    unawaited(
      _navigator()?.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              EpisodeDetailScreen(podcast: podcast, episode: hit.episode),
        ),
      ),
    );
  }

  /// Opens a transcript hit. With a time it plays the episode from that line
  /// (`playMomentProvider`: seeks when it is the loaded episode, else plays
  /// it from there), the same as a bookmark or a time in the notes: one tap,
  /// the way to hear what was found. Without a time (a transcript with no
  /// timing) there is nothing to seek to, so it opens the episode's detail.
  void transcript(TranscriptHit hit, {required String query}) {
    final start = hit.start;
    if (start == null) {
      episode(
        EpisodeHit(
          podcast: hit.podcast,
          episode: hit.episode,
          inTitle: false,
          started: false,
        ),
        query: query,
      );
      return;
    }
    remember(query);
    _ref.read(playMomentProvider)(
      _stored(hit.podcast.feedUrl, hit.podcast),
      hit.episode,
      start,
    );
  }

  /// The podcast and episode a bookmark names, when this device stores both.
  (Podcast, Episode)? resolve(Bookmark b) {
    final feed = normalizeFeedUrl(b.feedUrl);
    for (final p in _subscribed) {
      if (normalizeFeedUrl(p.feedUrl) != feed) continue;
      for (final e in p.episodes) {
        if (e.guid == b.guid) return (p, e);
      }
      return null;
    }
    return null;
  }

  /// Plays the episode of a bookmark from its moment (what a tap on the
  /// Bookmarks screen does). Nothing when the episode is not stored.
  void bookmark(BookmarkHit hit, {required String query}) {
    final found = resolve(hit.bookmark);
    if (found == null) return;
    remember(query);
    _ref.read(playMomentProvider)(found.$1, found.$2, hit.bookmark.position);
  }

  /// Opens a directory result: the podcast when it is followed, else its
  /// preview; a podcast followed from the preview then opens too.
  Future<void> discover(SearchResult result, {required String query}) {
    remember(query);
    return open(result);
  }

  /// [discover] without remembering a query (Discover shelves and rows).
  Future<void> open(SearchResult result) async {
    final navigator = _navigator();
    if (navigator == null) return;
    final feeds = {
      for (final url in result.candidateFeedUrls) normalizeFeedUrl(url),
    };
    for (final p in _subscribed) {
      if (feeds.contains(normalizeFeedUrl(p.feedUrl))) {
        await navigator.push<void>(
          MaterialPageRoute(builder: (_) => PodcastScreen(podcast: p)),
        );
        return;
      }
    }
    final followed = await navigator.push<Podcast>(
      MaterialPageRoute(builder: (_) => PodcastPreviewScreen(result: result)),
    );
    if (followed != null && navigator.mounted) {
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => PodcastScreen(podcast: followed)),
        ),
      );
    }
  }
}
