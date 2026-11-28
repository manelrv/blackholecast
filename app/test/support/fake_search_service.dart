import 'dart:async';

import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/search_service.dart';

import 'fake_search_repository.dart';

/// [SearchService] double for widget tests: no database.
///
/// The local groups are the scripted lists, whatever the query is (cut to the
/// limit; the total is the whole list). Discover asks [directory] (waits for
/// its `gate`, throws its `error`), so a test controls when and how the
/// directory answers. Links and empty queries answer as the real service.
class FakeSearchService implements SearchService {
  FakeSearchService({
    SearchRepository? directory,
    this.podcasts = const [],
    this.episodes = const [],
    this.transcripts = const [],
    this.bookmarks = const [],
  }) : directory = directory ?? FakeSearchRepository();

  final SearchRepository directory;
  List<Podcast> podcasts;
  List<EpisodeHit> episodes;
  List<TranscriptHit> transcripts;
  List<BookmarkHit> bookmarks;

  /// When set, the transcripts group waits for it (the real service adds it
  /// after the other local groups).
  Future<void>? transcriptsGate;

  /// Every call: the trimmed query and whether the directory was asked.
  final calls = <(String, bool)>[];

  SearchHits<T> _cut<T>(List<T> all, int? limit) =>
      SearchHits(limit == null ? all : all.take(limit).toList(), all.length);

  @override
  Stream<SearchResults> search(
    String query, {
    int? limitPerGroup = defaultSearchGroupLimit,
    bool includeDirectory = true,
  }) async* {
    final text = query.trim();
    calls.add((text, includeDirectory));
    final link = searchLink(text);
    if (link != null) {
      yield SearchResults(query: text, link: link);
      return;
    }
    if (foldedSearchWords(text).isEmpty) {
      yield SearchResults(query: text);
      return;
    }
    final first = SearchResults(
      query: text,
      podcasts: _cut(podcasts, limitPerGroup),
      episodes: _cut(episodes, limitPerGroup),
      bookmarks: _cut(bookmarks, limitPerGroup),
      transcriptsPending: true,
    );
    yield includeDirectory
        ? first.withDirectory(status: DirectoryStatus.loading)
        : first;
    await transcriptsGate;
    final local = first.withTranscripts(_cut(transcripts, limitPerGroup));
    if (!includeDirectory) {
      yield local;
      return;
    }
    yield local.withDirectory(status: DirectoryStatus.loading);
    try {
      final found = await directory.search(
        text,
        limit: limitPerGroup == null ? 20 : limitPerGroup.clamp(1, 50),
      );
      yield local.withDirectory(
        status: DirectoryStatus.ready,
        discover: _cut(found, limitPerGroup),
      );
    } on SearchException catch (e) {
      yield local.withDirectory(status: DirectoryStatus.failed, error: e.kind);
    }
  }
}

EpisodeHit episodeHitOf(
  Podcast podcast,
  Episode episode, {
  bool inTitle = true,
  bool started = false,
}) => EpisodeHit(
  podcast: podcast,
  episode: episode,
  inTitle: inTitle,
  started: started,
);
