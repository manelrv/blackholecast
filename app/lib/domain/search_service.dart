/// Unified search (T1 of `odd/tasks/unified-search.md`, S3, S7): one query,
/// grouped and ranked results from what the listener already has (their
/// podcasts, the episodes of those, their bookmarks) and from the directory.
///
/// Pure Dart: the stored implementation is `DriftSearchService`.
library;

import 'bookmark.dart';
import 'library_view.dart' show foldForSearch;
import 'podcast.dart';
import 'recent_searches.dart' show looksLikeFeedUrl;
import 'search_repository.dart';

/// How many results of each group the panel shows.
const defaultSearchGroupLimit = 5;

/// How many transcript episodes the search keeps: the best this many, and the
/// best this many started ones (see [SearchResults.transcripts]).
const transcriptEpisodeBudget = 500;

/// The most words of a query that count; the rest is ignored.
const maxSearchWords = 8;

/// What the directory ([SearchService.search] `includeDirectory`) is doing.
enum DirectoryStatus {
  /// Not asked: a link, an empty query, or the caller turned it off.
  idle,

  /// Asked, no answer yet (the local groups are already complete).
  loading,

  /// Answered; [SearchResults.discover] holds the answer.
  ready,

  /// Failed (offline, server down...); see [SearchResults.directoryError].
  /// The local groups are not affected.
  failed,
}

/// One group: the first results, up to the limit, and how many there are in
/// all (for a "see all" row).
class SearchHits<T> {
  const SearchHits(this.items, this.total);

  const SearchHits.empty() : items = const [], total = 0;

  final List<T> items;

  /// At least [items] length; larger when a limit cut the group. Episodes
  /// count at most the best 500 matches. The transcripts group counts the
  /// episodes within its work budget (see [SearchResults.transcripts]).
  final int total;

  bool get hasMore => total > items.length;
}

/// An episode of a subscribed podcast that matches.
class EpisodeHit {
  const EpisodeHit({
    required this.podcast,
    required this.episode,
    required this.inTitle,
    required this.started,
  });

  /// The podcast, without its episodes.
  final Podcast podcast;
  final Episode episode;

  /// Every word of the query is in the title (else only the notes match).
  final bool inTitle;

  /// In progress: some of it heard, not played.
  final bool started;
}

/// An episode whose transcript matches (transcripts, S3): the best matching
/// line, trimmed around the match, and when it is said.
class TranscriptHit {
  const TranscriptHit({
    required this.podcast,
    required this.episode,
    required this.snippet,
    this.start,
  });

  /// The podcast, without its episodes.
  final Podcast podcast;
  final Episode episode;

  /// Plain text of the best matching line, about 120 characters.
  final String snippet;

  /// When the line starts being said; null in a transcript without times
  /// (HTML or plain text).
  final Duration? start;
}

/// A bookmark whose note matches, with what names its episode when this
/// device stores it.
class BookmarkHit {
  const BookmarkHit({
    required this.bookmark,
    this.episodeTitle,
    this.podcastTitle,
  });

  final Bookmark bookmark;
  final String? episodeTitle;
  final String? podcastTitle;
}

/// The answer to one query. Groups, in the order the UI shows them: [link],
/// [podcasts], [episodes], [transcripts], [bookmarks], [discover].
class SearchResults {
  const SearchResults({
    this.query = '',
    this.link,
    this.podcasts = const SearchHits.empty(),
    this.episodes = const SearchHits.empty(),
    this.transcripts = const SearchHits.empty(),
    this.bookmarks = const SearchHits.empty(),
    this.discover = const SearchHits.empty(),
    this.directory = DirectoryStatus.idle,
    this.directoryError,
    this.transcriptsPending = false,
  });

  /// The text searched, trimmed.
  final String query;

  /// Set when the text is a URL (a feed or a page): the Add podcast path
  /// resolves it; no other group is filled then.
  final Uri? link;

  /// Subscribed podcasts matched on title and author.
  final SearchHits<Podcast> podcasts;

  /// Episodes of subscribed podcasts matched on title and notes.
  final SearchHits<EpisodeHit> episodes;

  /// Episodes whose transcript matches, one hit each ("In transcripts"), with
  /// the best line of each.
  ///
  /// Work budget and [SearchHits.total]: every matching line is ranked (bm25)
  /// and reduced to the best line of its episode; the best
  /// [transcriptEpisodeBudget] episodes by that line are kept, plus the best
  /// [transcriptEpisodeBudget] of the matching episodes that are started (in
  /// progress: being started breaks ties, so such an episode must not be lost
  /// to the cutoff). `total` is the number of those episodes, so at most twice
  /// the budget, and not the number of all matches. The matching line itself
  /// is read only for the episodes that are shown.
  final SearchHits<TranscriptHit> transcripts;

  /// True while [transcripts] is still being searched: the stream emits the
  /// other local groups first and adds this one after (it is the slowest
  /// local group), so it is empty until then. The UI shows nothing special.
  final bool transcriptsPending;
  final SearchHits<BookmarkHit> bookmarks;

  /// The directory's podcasts ([SearchRepository]).
  final SearchHits<SearchResult> discover;
  final DirectoryStatus directory;
  final SearchErrorKind? directoryError;

  SearchResults withDirectory({
    required DirectoryStatus status,
    SearchHits<SearchResult>? discover,
    SearchErrorKind? error,
  }) => SearchResults(
    query: query,
    link: link,
    podcasts: podcasts,
    episodes: episodes,
    transcripts: transcripts,
    bookmarks: bookmarks,
    discover: discover ?? this.discover,
    directory: status,
    directoryError: error,
    transcriptsPending: transcriptsPending,
  );

  /// The same results with the transcripts group answered ([pending] true
  /// keeps it marked as still being searched, for hits carried over).
  SearchResults withTranscripts(
    SearchHits<TranscriptHit> transcripts, {
    bool pending = false,
  }) => SearchResults(
    query: query,
    link: link,
    podcasts: podcasts,
    episodes: episodes,
    transcripts: transcripts,
    bookmarks: bookmarks,
    discover: discover,
    directory: directory,
    directoryError: directoryError,
    transcriptsPending: pending,
  );
}

abstract interface class SearchService {
  /// Searches [query].
  ///
  /// The stream first emits the local groups that are quick (podcasts,
  /// episodes, bookmarks; from the device, no network) with
  /// [SearchResults.transcriptsPending] true and [SearchResults.directory]
  /// loading when the directory is going to be asked, then the same groups
  /// plus transcripts (pending false; the directory still loading), then,
  /// once the directory answers or fails, the same groups plus Discover. The
  /// transcripts never delay the first emission. A stream that is
  /// cancelled stops waiting. [limitPerGroup] caps each group (null: no cap,
  /// for the full screen; the directory then gives its default 20). A link
  /// emits once with only [SearchResults.link]; an empty query emits empty
  /// results. Accents and case are ignored.
  ///
  /// The caller debounces typing. A directory failure never throws: it is
  /// in [SearchResults.directoryError].
  Stream<SearchResults> search(
    String query, {
    int? limitPerGroup = defaultSearchGroupLimit,
    bool includeDirectory = true,
  });
}

// --- query rules -------------------------------------------------------------

final _wordRun = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);

/// The words of [query]: runs of letters, marks and digits, as typed (quotes,
/// operators and punctuation only separate words), at most [maxSearchWords].
List<String> searchWords(String query) => [
  for (final m in _wordRun.allMatches(query).take(maxSearchWords)) m[0]!,
];

/// The words of [text] in lower case without accents (see [foldForSearch]).
List<String> foldedSearchWords(String text) => searchWords(foldForSearch(text));

/// The SQLite FTS5 `MATCH` expression for [query]: every word quoted (so
/// operators such as AND, NOT or `title:` are plain text and no quote can
/// break out), all required, the last one a prefix when it has two or more
/// characters (`"cambio" "clim"*`).
/// Null when [query] has no words.
String? ftsMatchQuery(String query) {
  final words = searchWords(query);
  if (words.isEmpty) return null;
  return [
    for (final (i, w) in words.indexed)
      // A one-letter prefix would expand to most of the index.
      i == words.length - 1 && w.length > 1 ? '"$w"*' : '"$w"',
  ].join(' ');
}

/// The URL when [text] is a link (see [looksLikeFeedUrl]), `https://` added
/// when it has no scheme; null otherwise.
Uri? searchLink(String text) {
  final trimmed = text.trim();
  if (!looksLikeFeedUrl(trimmed)) return null;
  final uri = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'https://$trimmed',
  );
  return uri != null && uri.hasAuthority && uri.host.isNotEmpty ? uri : null;
}

final _urlAttempt = RegExp(
  // A scheme (even with one slash), `www.`, or a host with a dot followed by
  // a path or query, anywhere in the text.
  r'(^|\s)([a-z][a-z0-9+.-]*:/|www\.|[^\s/?#]+\.[a-z]{2,}(:[^\s/]*)?[/?])',
  caseSensitive: false,
);

/// Whether [text] looks like an attempt at a link even when [searchLink]
/// cannot parse it (a typo in a pasted URL): such text may carry a private
/// feed token and is never sent to the directory.
bool looksLikeLinkAttempt(String text) => _urlAttempt.hasMatch(text);

/// How well a title matches [words] (folded query words, the last a prefix):
/// 3 the title is exactly the query, 2 it starts with the query, 1 it has all
/// the words, 0 not all of them (a notes-only match).
int titleTier(String title, List<String> words) {
  if (words.isEmpty) return 0;
  // Every title word, not only the first [maxSearchWords] (that cap is for
  // queries).
  final t = [for (final m in _wordRun.allMatches(foldForSearch(title))) m[0]!];
  bool matches(String word, String candidate, bool last) =>
      last ? candidate.startsWith(word) : candidate == word;
  if (t.length >= words.length) {
    var starts = true;
    for (final (i, w) in words.indexed) {
      if (!matches(w, t[i], i == words.length - 1)) {
        starts = false;
        break;
      }
    }
    if (starts) return t.length == words.length && t.last == words.last ? 3 : 2;
  }
  for (final (i, w) in words.indexed) {
    final last = i == words.length - 1;
    if (!t.any((c) => matches(w, c, last))) return 0;
  }
  return 1;
}
