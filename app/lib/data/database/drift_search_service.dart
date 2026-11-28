import 'dart:math';

import 'package:drift/drift.dart';

import '../../domain/library_view.dart' show foldForSearch;
import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../../domain/search_service.dart';
import '../../domain/transcript_index.dart' show transcriptSnippet;
import 'app_database.dart';
import 'drift_bookmark_repository.dart';
import 'row_mapping.dart';

/// [SearchService] over the device database and a [SearchRepository].
///
/// - Podcasts and bookmarks are matched in memory on text folded by
///   [foldForSearch] (case and accents ignored): every word of the query must
///   appear (as a substring).
/// - Episodes come from the FTS5 index `episode_search` (see
///   `episode_search_index.dart`): `MATCH` with [ftsMatchQuery], best 500 by
///   `bm25` with the title weighted [_titleWeight] times the notes, then
///   ordered here (see [_compareEpisodes]).
/// - Transcripts come from `transcript_search` (see
///   `transcript_search_index.dart`): the same `MATCH`, the best
///   [_transcriptCandidates] lines by `bm25`, one hit per episode with its
///   best line (see [_transcripts]).
class DriftSearchService implements SearchService {
  DriftSearchService(this._db, this._directory);

  final AppDatabase _db;
  final SearchRepository _directory;

  /// The most matches taken from the index.
  static const _candidates = 500;

  /// The most matching transcript lines taken from the index.
  static const _transcriptCandidates = 2000;

  /// bm25 weight of the title column relative to the notes (1).
  static const _titleWeight = 10.0;

  @override
  Stream<SearchResults> search(
    String query, {
    int? limitPerGroup = defaultSearchGroupLimit,
    bool includeDirectory = true,
  }) async* {
    final text = query.trim();
    final link = searchLink(text);
    if (link != null) {
      yield SearchResults(query: text, link: link);
      return;
    }
    final words = foldedSearchWords(text);
    if (words.isEmpty) {
      yield SearchResults(query: text);
      return;
    }
    final limit = limitPerGroup;
    // The directory starts now, in parallel with the local groups, but its
    // result is shown only after them. Link-like text never leaves the device.
    final discover = includeDirectory && !looksLikeLinkAttempt(text)
        ? _discover(text, limit)
        : null;
    final (podcasts, episodes, transcripts, bookmarks) = await (
      _podcasts(words, limit),
      _episodes(text, words, limit),
      _transcripts(text, words, limit),
      _bookmarks(words, limit),
    ).wait;
    final local = SearchResults(
      query: text,
      podcasts: podcasts,
      episodes: episodes,
      transcripts: transcripts,
      bookmarks: bookmarks,
    );
    if (discover == null) {
      yield local;
      return;
    }
    yield local.withDirectory(status: DirectoryStatus.loading);
    yield (await discover)(local);
  }

  /// Asks the directory; never throws (a failure becomes the failed status).
  Future<SearchResults Function(SearchResults)> _discover(
    String text,
    int? limit,
  ) async {
    try {
      final found = await _directory.search(
        text,
        // At least a full page, so total tells See all how many there are.
        limit: limit == null ? 20 : limit.clamp(20, 50),
      );
      final hits = SearchHits(
        limit == null ? found : found.take(limit).toList(),
        found.length,
      );
      return (SearchResults l) =>
          l.withDirectory(status: DirectoryStatus.ready, discover: hits);
    } on SearchException catch (e) {
      return (SearchResults l) =>
          l.withDirectory(status: DirectoryStatus.failed, error: e.kind);
    } catch (_) {
      return (SearchResults l) => l.withDirectory(
        status: DirectoryStatus.failed,
        error: SearchErrorKind.network,
      );
    }
  }

  SearchHits<T> _cut<T>(List<T> all, int? limit) => SearchHits(
    List.unmodifiable(limit == null ? all : all.take(limit)),
    all.length,
  );

  bool _hasAll(String folded, List<String> words) =>
      words.every(folded.contains);

  // --- your podcasts -----------------------------------------------------------

  Future<SearchHits<Podcast>> _podcasts(List<String> words, int? limit) async {
    final rows = await (_db.select(
      _db.podcasts,
    )..where((p) => p.removed.equals(false))).get();
    final hits = <(PodcastRow, int)>[];
    for (final r in rows) {
      final title = foldForSearch(r.title);
      final both = '$title ${foldForSearch(r.author ?? '')}';
      if (!_hasAll(both, words)) continue;
      // 3: the title starts with the query, 2: has every word, 1: the author.
      final tier = title.startsWith(words.join(' '))
          ? 3
          : _hasAll(title, words)
          ? 2
          : 1;
      hits.add((r, tier));
    }
    hits.sort((a, b) {
      final byTier = b.$2.compareTo(a.$2);
      if (byTier != 0) return byTier;
      final byTitle = foldForSearch(a.$1.title)
          .compareTo(foldForSearch(b.$1.title));
      return byTitle != 0 ? byTitle : a.$1.feedUrl.compareTo(b.$1.feedUrl);
    });
    return _cut([for (final h in hits) podcastFromRow(h.$1, const [])], limit);
  }

  // --- episodes ----------------------------------------------------------------

  Future<SearchHits<EpisodeHit>> _episodes(
    String text,
    List<String> words,
    int? limit,
  ) async {
    final match = ftsMatchQuery(text);
    if (match == null) return const SearchHits.empty();
    final found = await _db
        .customSelect(
          // The best matches, plus every started match: being started breaks
          // ties, so a started episode must not be lost to the cutoff.
          'SELECT feed_url, guid, rank FROM ('
          'SELECT feed_url, guid, '
          'bm25(episode_search, 0.0, 0.0, $_titleWeight, 1.0) AS rank '
          'FROM episode_search WHERE episode_search MATCH ?1 '
          'ORDER BY rank LIMIT $_candidates) '
          'UNION '
          'SELECT episode_search.feed_url, episode_search.guid, '
          'bm25(episode_search, 0.0, 0.0, $_titleWeight, 1.0) '
          'FROM episode_search JOIN episode_states st '
          'ON st.feed_url = episode_search.feed_url '
          'AND st.guid = episode_search.guid '
          'WHERE episode_search MATCH ?1 AND st.position_ms > 0 '
          'AND st.played = 0',
          variables: [Variable.withString(match)],
          readsFrom: {_db.episodes, _db.episodeStates},
        )
        .get();
    if (found.isEmpty) return const SearchHits.empty();
    final rank = {
      for (final r in found)
        (r.read<String>('feed_url'), r.read<String>('guid')): r.read<double>(
          'rank',
        ),
    };
    final feeds = {for (final k in rank.keys) k.$1};
    final guids = {for (final k in rank.keys) k.$2};
    final episodes = [
      for (final e in await (_db.select(
        _db.episodes,
      )..where((e) => e.feedUrl.isIn(feeds) & e.guid.isIn(guids))).get())
        if (rank.containsKey((e.feedUrl, e.guid))) e,
    ];
    final started = {
      for (final s
          in await (_db.select(_db.episodeStates)..where(
                (s) =>
                    s.feedUrl.isIn(feeds) &
                    s.guid.isIn(guids) &
                    s.positionMs.isBiggerThanValue(0) &
                    s.played.equals(false),
              ))
              .get())
        (s.feedUrl, s.guid),
    };
    final podcastRows = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.isIn(feeds) & p.removed.equals(false))).get())
        p.feedUrl: p,
    };
    final scored = <_Scored>[];
    for (final e in episodes) {
      final podcast = podcastRows[e.feedUrl];
      if (podcast == null) continue;
      final key = (e.feedUrl, e.guid);
      scored.add(
        _Scored(
          e,
          podcast,
          tier: titleTier(e.title, words),
          // Relevance is equal when bm25 agrees to 6 decimals.
          bm25: (rank[key]! * 1e6).round(),
          started: started.contains(key),
        ),
      );
    }
    scored.sort(_compareEpisodes);
    return _cut([
      for (final s in scored)
        EpisodeHit(
          podcast: podcastFromRow(s.podcast, const []),
          episode: episodeFromRow(s.episode),
          inTitle: s.tier > 0,
          started: s.started,
        ),
    ], limit);
  }

  /// S7: relevance first (the title tier: exact, prefix, all words in the
  /// title, notes only; then bm25, lower is better), then at equal relevance
  /// started episodes, then the newer (an undated one last), then title and
  /// GUID so the order is stable.
  static int _compareEpisodes(_Scored a, _Scored b) {
    final byTier = b.tier.compareTo(a.tier);
    if (byTier != 0) return byTier;
    final byRank = a.bm25.compareTo(b.bm25);
    if (byRank != 0) return byRank;
    if (a.started != b.started) return a.started ? -1 : 1;
    final da = a.episode.publishedAt;
    final db = b.episode.publishedAt;
    if (da != db) {
      if (da == null) return 1;
      if (db == null) return -1;
      return db.compareTo(da);
    }
    final byTitle = foldForSearch(a.episode.title)
        .compareTo(foldForSearch(b.episode.title));
    return byTitle != 0 ? byTitle : a.episode.guid.compareTo(b.episode.guid);
  }

  // --- transcripts -------------------------------------------------------------

  /// Episodes whose transcript matches: the best [_transcriptCandidates]
  /// lines by bm25, plus every matching line of a started episode (being
  /// started breaks ties, as for episodes), reduced to one line per episode
  /// (the lowest bm25; at equal relevance the earliest, a line without a time
  /// last). Episodes are ordered like [_compareEpisodes] without the title
  /// tier: relevance, then started, then newer, then title and GUID.
  Future<SearchHits<TranscriptHit>> _transcripts(
    String text,
    List<String> words,
    int? limit,
  ) async {
    final match = ftsMatchQuery(text);
    if (match == null) return const SearchHits.empty();
    final found = await _db
        .customSelect(
          'SELECT feed_url, guid, start_ms, text, rank FROM ('
          'SELECT feed_url, guid, start_ms, text, '
          'bm25(transcript_search, 0.0, 0.0, 0.0, 1.0) AS rank '
          'FROM transcript_search WHERE transcript_search MATCH ?1 '
          'ORDER BY rank LIMIT $_transcriptCandidates) '
          'UNION '
          'SELECT transcript_search.feed_url, transcript_search.guid, '
          'transcript_search.start_ms, transcript_search.text, '
          'bm25(transcript_search, 0.0, 0.0, 0.0, 1.0) '
          'FROM transcript_search JOIN episode_states st '
          'ON st.feed_url = transcript_search.feed_url '
          'AND st.guid = transcript_search.guid '
          'WHERE transcript_search MATCH ?1 AND st.position_ms > 0 '
          'AND st.played = 0',
          variables: [Variable.withString(match)],
          readsFrom: {_db.episodes, _db.episodeStates},
        )
        .get();
    if (found.isEmpty) return const SearchHits.empty();
    // Relevance is equal when bm25 agrees to 6 decimals.
    final best = <(String, String), _Line>{};
    for (final r in found) {
      final line = _Line(
        (r.read<double>('rank') * 1e6).round(),
        r.readNullable<int>('start_ms'),
        r.read<String>('text'),
      );
      final key = (r.read<String>('feed_url'), r.read<String>('guid'));
      final current = best[key];
      if (current == null || line.beats(current)) best[key] = line;
    }
    final feeds = {for (final k in best.keys) k.$1};
    final guids = {for (final k in best.keys) k.$2};
    final episodes = [
      for (final e in await (_db.select(
        _db.episodes,
      )..where((e) => e.feedUrl.isIn(feeds) & e.guid.isIn(guids))).get())
        if (best.containsKey((e.feedUrl, e.guid))) e,
    ];
    final started = {
      for (final s
          in await (_db.select(_db.episodeStates)..where(
                (s) =>
                    s.feedUrl.isIn(feeds) &
                    s.guid.isIn(guids) &
                    s.positionMs.isBiggerThanValue(0) &
                    s.played.equals(false),
              ))
              .get())
        (s.feedUrl, s.guid),
    };
    final podcastRows = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.isIn(feeds) & p.removed.equals(false))).get())
        p.feedUrl: p,
    };
    final scored = <_ScoredLine>[];
    for (final e in episodes) {
      final podcast = podcastRows[e.feedUrl];
      if (podcast == null) continue;
      final key = (e.feedUrl, e.guid);
      scored.add(_ScoredLine(e, podcast, best[key]!, started.contains(key)));
    }
    scored.sort((a, b) {
      final byRank = a.line.bm25.compareTo(b.line.bm25);
      if (byRank != 0) return byRank;
      if (a.started != b.started) return a.started ? -1 : 1;
      final da = a.episode.publishedAt;
      final db = b.episode.publishedAt;
      if (da != db) {
        if (da == null) return 1;
        if (db == null) return -1;
        return db.compareTo(da);
      }
      final byTitle = foldForSearch(a.episode.title)
          .compareTo(foldForSearch(b.episode.title));
      return byTitle != 0 ? byTitle : a.episode.guid.compareTo(b.episode.guid);
    });
    return _cut([
      for (final s in scored)
        TranscriptHit(
          podcast: podcastFromRow(s.podcast, const []),
          episode: episodeFromRow(s.episode),
          snippet: transcriptSnippet(s.line.text, words),
          start: s.line.startMs == null
              ? null
              : Duration(milliseconds: s.line.startMs!),
        ),
    ], limit);
  }

  // --- your bookmarks ----------------------------------------------------------

  Future<SearchHits<BookmarkHit>> _bookmarks(
    List<String> words,
    int? limit,
  ) async {
    final rows =
        await (_db.select(_db.bookmarks)
              ..where((b) => b.removed.equals(false))
              ..orderBy([
                (b) => OrderingTerm.desc(b.createdAt),
                (b) => OrderingTerm.desc(b.updatedAt),
                (b) => OrderingTerm.asc(b.id),
              ]))
            .get();
    final matching = [
      for (final r in rows)
        if (_hasAll(foldForSearch(r.note), words)) r,
    ];
    final shown = limit == null ? matching : matching.take(max(0, limit));
    final hits = <BookmarkHit>[];
    for (final r in shown) {
      final episode =
          await (_db.select(_db.episodes)..where(
                (e) => e.feedUrl.equals(r.feedUrl) & e.guid.equals(r.guid),
              ))
              .getSingleOrNull();
      final podcast = await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.equals(r.feedUrl))).getSingleOrNull();
      hits.add(
        BookmarkHit(
          bookmark: DriftBookmarkRepository.fromRow(r),
          episodeTitle: episode?.title,
          podcastTitle: podcast?.title,
        ),
      );
    }
    return SearchHits(List.unmodifiable(hits), matching.length);
  }
}

class _Scored {
  _Scored(
    this.episode,
    this.podcast, {
    required this.tier,
    required this.bm25,
    required this.started,
  });

  final EpisodeRow episode;
  final PodcastRow podcast;
  final int tier;
  final int bm25;
  final bool started;
}

/// A matching transcript line: [bm25] in millionths (lower is better).
class _Line {
  _Line(this.bm25, this.startMs, this.text);

  final int bm25;
  final int? startMs;
  final String text;

  /// Better relevance, then the earlier line (one with a time before one
  /// without), then the text so the choice is stable.
  bool beats(_Line other) {
    if (bm25 != other.bm25) return bm25 < other.bm25;
    final a = startMs, b = other.startMs;
    if (a != b) {
      if (a == null) return false;
      if (b == null) return true;
      return a < b;
    }
    return text.compareTo(other.text) < 0;
  }
}

class _ScoredLine {
  _ScoredLine(this.episode, this.podcast, this.line, this.started);

  final EpisodeRow episode;
  final PodcastRow podcast;
  final _Line line;
  final bool started;
}
