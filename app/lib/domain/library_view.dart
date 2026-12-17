/// The Library's all-podcasts view (ux-review T4a): how the subscriptions are
/// shown (folders or one list), how the list is sorted and searched.
///
/// Pure Dart: the stored preference lives behind `libraryPreferencesProvider`.
library;

import 'episode_state_repository.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// How the Podcasts section of the Library shows the subscriptions.
enum LibraryView {
  /// Every subscription in one list, ignoring folders.
  all,

  /// Folder cards, then the podcasts in no folder.
  folders;

  /// The stored [name]; null (never chosen) or an unknown value reads as
  /// null, so [LibraryPreferences.viewFor] picks the default.
  static LibraryView? parse(String? value) {
    for (final view in values) {
      if (view.name == value) return view;
    }
    return null;
  }
}

/// How the all-podcasts list is ordered. Ties are always broken by title.
enum PodcastSort {
  /// Newest episode first (episodes without a date count as none); podcasts
  /// with no dated episode go last.
  latestEpisode,

  /// By title, ignoring case and accents.
  aToZ,

  /// Most unplayed episodes first (not played, not archived: D20).
  mostUnplayed,

  /// Most recently subscribed first.
  recentlyAdded,

  /// Most time listened first, all time; podcasts never listened to go last.
  mostListened;

  /// The stored [name]; null or an unknown value reads as [latestEpisode].
  static PodcastSort parse(String? value) {
    for (final sort in values) {
      if (sort.name == value) return sort;
    }
    return latestEpisode;
  }
}

/// The remembered choices of the Library (device only, never synced).
class LibraryPreferences {
  const LibraryPreferences({this.view, this.sort = PodcastSort.latestEpisode});

  /// What the user picked; null until they do (nothing is stored then).
  final LibraryView? view;
  final PodcastSort sort;

  /// The view to show: the stored choice, else Folders when the user has at
  /// least one folder and All when not.
  LibraryView viewFor({required bool hasFolders}) =>
      view ?? (hasFolders ? LibraryView.folders : LibraryView.all);

  LibraryPreferences copyWith({LibraryView? view, PodcastSort? sort}) =>
      LibraryPreferences(view: view ?? this.view, sort: sort ?? this.sort);

  @override
  bool operator ==(Object other) =>
      other is LibraryPreferences && other.view == view && other.sort == sort;

  @override
  int get hashCode => Object.hash(view, sort);
}

/// Where the Library's choices are kept.
abstract interface class LibraryPreferencesRepository {
  /// The choices; emits on listen and after every change.
  Stream<LibraryPreferences> watch();

  Future<void> setView(LibraryView view);

  Future<void> setSort(PodcastSort sort);
}

/// The newest publication time among the episodes of [podcast]; null when no
/// episode has one.
DateTime? latestEpisodeAt(Podcast podcast) {
  DateTime? latest;
  for (final e in podcast.episodes) {
    final at = e.publishedAt;
    if (at != null && (latest == null || at.isAfter(latest))) latest = at;
  }
  return latest;
}

/// How many episodes of [podcast] are unplayed: not played and not archived
/// (D20). [states] is by episode; an episode without an entry is untouched.
int unplayedEpisodes(Podcast podcast, Map<EpisodeRef, EpisodeState> states) {
  var count = 0;
  for (final e in podcast.episodes) {
    final state = states[EpisodeRef(podcast.feedUrl, e.guid)];
    if (state == null || (!state.played && !state.archived)) count++;
  }
  return count;
}

/// [podcasts] ordered by [sort]; ties by title (see [foldForSearch]).
///
/// [states] feeds [PodcastSort.mostUnplayed]; [listened] is the time listened
/// all time by normalized feed URL and feeds [PodcastSort.mostListened]
/// (absent or zero counts as never listened).
List<Podcast> sortPodcasts(
  Iterable<Podcast> podcasts,
  PodcastSort sort, {
  Map<EpisodeRef, EpisodeState> states = const {},
  Map<Uri, Duration> listened = const {},
}) {
  // Each podcast's folded title and sort value are computed once, not on every
  // comparison (the newest episode date and the unplayed count walk every
  // episode).
  final items = [
    for (final p in podcasts) (podcast: p, folded: foldForSearch(p.title)),
  ];
  int byTitle(_Sortable x, _Sortable y) {
    final folded = x.folded.compareTo(y.folded);
    return folded != 0 ? folded : x.podcast.title.compareTo(y.podcast.title);
  }

  /// Descending by the value of [value]; null values last.
  List<_Sortable> descending<T extends Comparable<Object>>(
    T? Function(Podcast) value,
  ) {
    final valued = [for (final i in items) (item: i, value: value(i.podcast))];
    valued.sort((p, q) {
      final x = p.value, y = q.value;
      if (x == null && y == null) return byTitle(p.item, q.item);
      if (x == null) return 1;
      if (y == null) return -1;
      final c = y.compareTo(x);
      return c != 0 ? c : byTitle(p.item, q.item);
    });
    return [for (final v in valued) v.item];
  }

  final ordered = switch (sort) {
    PodcastSort.latestEpisode => descending<DateTime>(latestEpisodeAt),
    PodcastSort.aToZ => items..sort(byTitle),
    PodcastSort.mostUnplayed => descending<num>(
      (p) => unplayedEpisodes(p, states),
    ),
    PodcastSort.recentlyAdded => descending<DateTime>((p) => p.addedAt),
    PodcastSort.mostListened => descending<num>((p) {
      final time = listened[normalizeFeedUrl(p.feedUrl)];
      return time == null || time <= Duration.zero ? null : time.inMicroseconds;
    }),
  };
  return [for (final i in ordered) i.podcast];
}

typedef _Sortable = ({Podcast podcast, String folded});

/// The podcasts whose title contains [query], ignoring case and accents and
/// leading and trailing white space; an empty query keeps every podcast.
List<Podcast> searchPodcasts(Iterable<Podcast> podcasts, String query) {
  final needle = foldForSearch(query.trim());
  if (needle.isEmpty) return podcasts.toList();
  return [
    for (final p in podcasts)
      if (foldForSearch(p.title).contains(needle)) p,
  ];
}

const _folds = {
  'a': 'àáâãäåāăą',
  'c': 'çćĉċč',
  'd': 'ďđ',
  'e': 'èéêëēĕėęě',
  'g': 'ĝğġģ',
  'h': 'ĥħ',
  'i': 'ìíîïĩīĭįı',
  'j': 'ĵ',
  'k': 'ķ',
  'l': 'ĺļľŀł',
  'n': 'ñńņňŉ',
  'o': 'òóôõöøōŏő',
  'r': 'ŕŗř',
  's': 'śŝşš',
  't': 'ţťŧ',
  'u': 'ùúûüũūŭůűų',
  'w': 'ŵ',
  'y': 'ýÿŷ',
  'z': 'źżž',
};

final _foldMap = {
  for (final e in _folds.entries)
    for (final rune in e.value.runes) rune: e.key,
};

/// [text] lower-cased with the Latin accents removed (`Ñandú` → `nandu`), the
/// form titles are compared and searched in. Decomposed accents (a letter
/// plus a combining mark, U+0300-U+036F) fold like precomposed ones.
String foldForSearch(String text) {
  final out = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    if (rune >= 0x0300 && rune <= 0x036f) continue;
    final mapped = _foldMap[rune];
    out.write(mapped ?? String.fromCharCode(rune));
  }
  return out.toString();
}
