import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../domain/library_view.dart' show foldForSearch;
import '../../domain/local_files.dart' show localFilesFeedUrlText;
import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../../domain/search_service.dart';
import '../../domain/transcript_index.dart' show transcriptSnippet;
import 'app_database.dart';
import '../local_files/drift_local_file_library.dart'
    show defaultLocalFilesDirectory, localFileFromRow;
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
///   `transcript_search_index.dart`): the same `MATCH`, every matching line
///   ranked by `bm25` and reduced in SQL to the best line of its episode, the
///   best [transcriptEpisodeBudget] episodes (and the best started ones)
///   kept, each with its best line's text and time from the same statement (see [_transcripts]). They are
///   emitted after the other local groups.
class DriftSearchService implements SearchService {
  DriftSearchService(
    this._db,
    this._directory, {
    Future<Directory> Function()? localFilesDirectory,
  }) : _localFilesDirectory = localFilesDirectory ?? defaultLocalFilesDirectory;

  final AppDatabase _db;
  final SearchRepository _directory;

  /// The folder of the copies of My files (a hit's cover is a path in it).
  final Future<Directory> Function() _localFilesDirectory;

  /// The most matches taken from the index.
  static const _candidates = 500;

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
    final (podcasts, episodes, bookmarks) = await (
      _podcasts(words, limit),
      _episodes(text, words, limit),
      _bookmarks(words, limit),
    ).wait;
    // The quick groups first: the transcripts (the slowest query) never
    // delay them.
    final quick = SearchResults(
      query: text,
      podcasts: podcasts,
      episodes: episodes,
      bookmarks: bookmarks,
      transcriptsPending: true,
    );
    yield discover == null
        ? quick
        : quick.withDirectory(status: DirectoryStatus.loading);
    final local = quick.withTranscripts(
      await _transcriptsSafely(text, words, limit),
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

  /// [_transcripts], or an empty group when it fails: search in transcripts
  /// is optional and never takes the other groups down.
  Future<SearchHits<TranscriptHit>> _transcriptsSafely(
    String text,
    List<String> words,
    int? limit,
  ) async {
    try {
      return await _transcripts(text, words, limit);
    } catch (e) {
      // Optional group: reported (type only, the text is the listener's) and
      // left empty.
      debugPrint('Transcript search failed (${e.runtimeType}).');
      return const SearchHits.empty();
    }
  }

  /// Episodes whose transcript matches, one hit each with its best line.
  ///
  /// In one query: every matching line is ranked by bm25 (an FTS5 subquery,
  /// nothing else is read from the index), each episode keeps its best line
  /// (lowest rank, rounded to 6 decimals; at equal relevance the earliest
  /// line, which has the lowest id) and the best [transcriptEpisodeBudget]
  /// episodes are kept, plus the best [transcriptEpisodeBudget] started ones
  /// (being started breaks ties, so a started episode must not be lost to the
  /// cutoff). Episodes are then ordered like [_compareEpisodes] without the
  /// title tier: relevance, then started, then newer, then title and GUID. The
  /// text and time of the best line come from the same statement.
  /// `total` is the number of kept episodes (see [SearchResults.transcripts]).
  Future<SearchHits<TranscriptHit>> _transcripts(
    String text,
    List<String> words,
    int? limit,
  ) async {
    final match = ftsMatchQuery(text);
    if (match == null) return const SearchHits.empty();
    final found = await _db
        .customSelect(
          transcriptRankingQuery,
          variables: [Variable.withString(match)],
          readsFrom: {_db.transcriptLines, _db.episodeStates, _db.downloads},
        )
        .get();
    if (found.isEmpty) return const SearchHits.empty();
    final best = <(String, String), _Line>{
      for (final r in found)
        (r.read<String>('feed_url'), r.read<String>('guid')): _Line(
          r.read<int>('key'),
          r.read<int>('started') == 1,
          r.read<String>('text'),
          r.read<int?>('start_ms'),
        ),
    };
    final feeds = {for (final k in best.keys) k.$1};
    final guids = {for (final k in best.keys) k.$2};
    final episodes = [
      for (final e in await (_db.select(
        _db.episodes,
      )..where((e) => e.feedUrl.isIn(feeds) & e.guid.isIn(guids))).get())
        if (best.containsKey((e.feedUrl, e.guid))) e,
    ];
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
      scored.add(
        _ScoredLine(
          podcastFromRow(podcast, const []),
          episodeFromRow(e),
          best[(e.feedUrl, e.guid)]!,
        ),
      );
    }
    // The transcripts of files of My files that are still stored.
    if (feeds.contains(localFilesFeedUrlText)) {
      final files = await (_db.select(
        _db.localFiles,
      )..where((f) => f.id.isIn(guids))).get();
      if (files.isNotEmpty) {
        final folder = (await _localFilesDirectory()).path;
        for (final row in files) {
          final line = best[(localFilesFeedUrlText, row.id)];
          if (line == null) continue;
          final file = localFileFromRow(row, folder);
          scored.add(_ScoredLine(file.podcast, file.episode, line));
        }
      }
    }
    scored.sort((a, b) {
      final byRank = a.line.bm25.compareTo(b.line.bm25);
      if (byRank != 0) return byRank;
      if (a.line.started != b.line.started) return a.line.started ? -1 : 1;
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
    final shown = limit == null ? scored : scored.take(max(0, limit)).toList();
    final hits = [
      for (final s in shown)
        TranscriptHit(
          podcast: s.podcast,
          episode: s.episode,
          snippet: transcriptSnippet(s.line.text, words),
          start: s.line.startMs == null
              ? null
              : Duration(milliseconds: s.line.startMs!),
        ),
    ];
    return SearchHits(List.unmodifiable(hits), scored.length);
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

/// The best matching line of a transcript, as the SQL key `bm25 in millionths
/// * 2^32 + line id` (lower is better; see [DriftSearchService._transcripts]).
class _Line {
  _Line(int key, this.started, this.text, this.startMs) : bm25 = key >> 32;

  final int bm25;
  final bool started;
  final String text;
  final int? startMs;
}

class _ScoredLine {
  _ScoredLine(this.podcast, this.episode, this.line);

  final Podcast podcast;
  final Episode episode;
  final _Line line;
}

/// The ranking query of [DriftSearchService._transcripts] (`?1` is the FTS5
/// `MATCH` text).
///
/// `rank` is bm25 with the default weight (one column). key = rank in
/// millionths * 2^32 + line id: MIN picks the best line (ties: lowest id) and
/// the key carries both. `per` is used twice, so it is declared
/// `AS MATERIALIZED` (needs SQLite 3.35+: the library bundled by
/// `sqlite3_flutter_libs` is newer, and a test checks the version in use, so
/// a desktop build that links an older system library fails there): it is
/// computed once, never inlined into each reference. The final SELECT reads
/// the line's text and start_ms by id: one statement, one snapshot.
@visibleForTesting
const transcriptRankingQuery =
    'WITH per AS MATERIALIZED ('
    'SELECT l.feed_url AS feed_url, l.guid AS guid, '
    'MIN(CAST(ROUND(m.rank * 1000000) AS INTEGER) * 4294967296 + l.id) '
    'AS key, '
    'EXISTS (SELECT 1 FROM episode_states st '
    'WHERE st.feed_url = l.feed_url AND st.guid = l.guid '
    'AND st.position_ms > 0 AND st.played = 0) AS started '
    'FROM (SELECT rowid AS id, rank '
    'FROM transcript_search WHERE transcript_search MATCH ?1) m '
    'JOIN transcript_lines l ON l.id = m.id '
    // Rows only a deleted download held (its cleanup failed, R1-004 of #83)
    // are not found, whatever the cleanup did.
    "WHERE NOT EXISTS (SELECT 1 FROM transcript_indexed i "
    "WHERE i.feed_url = l.feed_url AND i.guid = l.guid "
    "AND i.source = 'download' AND NOT EXISTS (SELECT 1 FROM downloads d "
    'WHERE d.feed_url = l.feed_url AND d.guid = l.guid)) '
    'GROUP BY l.feed_url, l.guid) '
    'SELECT u.feed_url AS feed_url, u.guid AS guid, u.key AS key, '
    'u.started AS started, t.text AS text, t.start_ms AS start_ms FROM ('
    'SELECT feed_url, guid, key, started FROM '
    '(SELECT * FROM per ORDER BY key LIMIT $transcriptEpisodeBudget) '
    'UNION '
    'SELECT feed_url, guid, key, started FROM '
    '(SELECT * FROM per WHERE started = 1 ORDER BY key '
    'LIMIT $transcriptEpisodeBudget)) u '
    'JOIN transcript_lines t ON t.id = (u.key & 4294967295)';
