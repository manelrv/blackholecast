/// Smart lists (S2, S3): saved episode filters that evaluate themselves.
///
/// Pure Dart. The model and its validation mirror the server's rules for the
/// `smart_list` sync kind (`server/internal/httpapi/smartlist.go`), so a list
/// that fails here is never sent. The JSON shape is the wire shape of
/// `SyncSmartListDefinition`; the mapping to the generated model lives in
/// `data/sync/`.
library;

import 'dart:convert';

import 'dart:math';

import 'download.dart';
import 'episode_list.dart' show displayEpisodeTitle;
import 'episode_state_repository.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// Colour tokens of a list (text-coloured marker; the app maps each to a
/// theme colour). The names are the wire values.
enum SmartListColour {
  mist,
  sky,
  sage,
  sand,
  rose,
  violet;

  static SmartListColour? fromToken(Object? token) {
    for (final c in values) {
      if (c.name == token) return c;
    }
    return null;
  }
}

/// A listening state an episode can be in (the `states` of a definition).
enum SmartListState {
  /// Not played and not started.
  unplayed('unplayed'),

  /// Started (a saved position), not played.
  inProgress('in_progress'),

  /// Played.
  played('played');

  const SmartListState(this.token);

  /// The wire value.
  final String token;

  static SmartListState? fromToken(Object? token) {
    for (final s in values) {
      if (s.token == token) return s;
    }
    return null;
  }
}

/// How the episodes of a list are ordered.
enum SmartListSort {
  newest,
  oldest,
  shortest,
  longest;

  static SmartListSort? fromToken(Object? token) {
    for (final s in values) {
      if (s.name == token) return s;
    }
    return null;
  }
}

/// What is wrong with a list; the same checks the server makes.
enum SmartListIssue {
  /// Not a lower-case canonical UUID.
  id,

  /// Empty, blank, over 80 characters or with control characters.
  name,

  /// Empty, over 500 entries, or a feed URL the server would refuse.
  podcasts,

  /// Over 50 entries, a repeat, or an id that is not a lower-case canonical
  /// UUID (an empty list is not an issue: it is simply not sent).
  folders,

  /// Empty or with a repeated state.
  states,

  /// A bound outside 0 to 1440, or min above max.
  minutes,

  /// Outside 1 to 3650.
  publishedWithinDays,

  /// Over 20 words, or a word that is empty, blank, over 40 characters or
  /// with control characters.
  words,

  /// Outside 1 to 500.
  limit,

  /// Outside 1 to 100, or missing while auto-download is on.
  keep,

  /// The definition encoded as JSON is over [maxSmartListDefinitionBytes]
  /// (the server's limit): it could never sync.
  tooLarge,
}

/// The most the server takes of a definition as sent (UTF-8 JSON bytes).
const maxSmartListDefinitionBytes = 65536;

const maxSmartListNameLength = 80;
const maxSmartListPodcasts = 500;
const maxSmartListFolders = 50;
const maxSmartListWords = 20;
const maxSmartListWordLength = 40;
const maxSmartListMinutes = 1440;
const maxSmartListWithinDays = 3650;
const maxSmartListLimit = 500;
const maxSmartListKeep = 100;

/// The filter, sort, limit and automation of a smart list: exactly the keys
/// of the server's `SyncSmartListDefinition`.
class SmartListDefinition {
  const SmartListDefinition({
    this.podcasts,
    this.folders = const [],
    this.states = const [SmartListState.unplayed, SmartListState.inProgress],
    this.downloadedOnly = false,
    this.includeArchived = false,
    this.minMinutes,
    this.maxMinutes,
    this.publishedWithinDays,
    this.includeWords = const [],
    this.excludeWords = const [],
    this.sort = SmartListSort.newest,
    this.limit,
    this.autoDownload = false,
    this.keep,
    this.notifyNew = false,
  });

  /// Feed URLs (normalized, see `normalizeFeedUrl`) the list takes episodes
  /// from; null is every subscribed podcast.
  final List<String>? podcasts;

  /// Ids of the folders (D24) whose podcasts the list takes episodes from;
  /// empty is no folder filter and is never sent (the server refuses `[]` and
  /// `null`). With [podcasts] too, a podcast matches when it is in that list
  /// or in one of these folders; with [podcasts] null and folders given, only
  /// the folders' podcasts match. An id of a folder that does not exist (or is
  /// deleted) matches nothing.
  final List<String> folders;

  /// Any of these states matches.
  final List<SmartListState> states;
  final bool downloadedOnly;
  final bool includeArchived;
  final int? minMinutes;
  final int? maxMinutes;
  final int? publishedWithinDays;

  /// An episode must contain at least one (when there is any).
  final List<String> includeWords;

  /// An episode must contain none.
  final List<String> excludeWords;
  final SmartListSort sort;
  final int? limit;
  final bool autoDownload;

  /// How many auto-downloaded episodes to keep; required with [autoDownload].
  final int? keep;
  final bool notifyNew;

  /// This definition with the podcast URLs normalized (and repeated ones
  /// dropped), the words trimmed (repeats dropped) and a repeated state
  /// dropped: the form the repository stores. Only for a definition that is
  /// already valid; it never repairs an invalid one.
  SmartListDefinition normalized() {
    List<String> words(List<String> list) => [
      for (final w in list.map((w) => w.trim()).toSet())
        if (w.isNotEmpty) w,
    ];
    final urls = podcasts;
    return copyWith(
      podcasts: urls == null
          ? null
          : {
              for (final u in urls)
                if (Uri.tryParse(u) != null)
                  normalizeFeedUrl(Uri.parse(u)).toString()
                else
                  u,
            }.toList(),
      clearPodcasts: urls == null,
      states: states.toSet().toList(),
      folders: folders,
      includeWords: words(includeWords),
      excludeWords: words(excludeWords),
    );
  }

  SmartListDefinition copyWith({
    List<String>? podcasts,
    bool clearPodcasts = false,
    List<String>? folders,
    List<SmartListState>? states,
    bool? downloadedOnly,
    bool? includeArchived,
    int? minMinutes,
    bool clearMinMinutes = false,
    int? maxMinutes,
    bool clearMaxMinutes = false,
    int? publishedWithinDays,
    bool clearPublishedWithinDays = false,
    List<String>? includeWords,
    List<String>? excludeWords,
    SmartListSort? sort,
    int? limit,
    bool clearLimit = false,
    bool? autoDownload,
    int? keep,
    bool clearKeep = false,
    bool? notifyNew,
  }) => SmartListDefinition(
    podcasts: clearPodcasts ? null : (podcasts ?? this.podcasts),
    folders: folders ?? this.folders,
    states: states ?? this.states,
    downloadedOnly: downloadedOnly ?? this.downloadedOnly,
    includeArchived: includeArchived ?? this.includeArchived,
    minMinutes: clearMinMinutes ? null : (minMinutes ?? this.minMinutes),
    maxMinutes: clearMaxMinutes ? null : (maxMinutes ?? this.maxMinutes),
    publishedWithinDays: clearPublishedWithinDays
        ? null
        : (publishedWithinDays ?? this.publishedWithinDays),
    includeWords: includeWords ?? this.includeWords,
    excludeWords: excludeWords ?? this.excludeWords,
    sort: sort ?? this.sort,
    limit: clearLimit ? null : (limit ?? this.limit),
    autoDownload: autoDownload ?? this.autoDownload,
    keep: clearKeep ? null : (keep ?? this.keep),
    notifyNew: notifyNew ?? this.notifyNew,
  );

  /// The problems of the definition (empty when the server would accept it).
  Set<SmartListIssue> get issues {
    final found = <SmartListIssue>{};
    final urls = podcasts;
    if (urls != null &&
        (urls.isEmpty ||
            urls.length > maxSmartListPodcasts ||
            !urls.every(isSyncableFeedUrl))) {
      found.add(SmartListIssue.podcasts);
    }
    if (folders.length > maxSmartListFolders ||
        folders.toSet().length != folders.length ||
        !folders.every(isCanonicalUuid)) {
      found.add(SmartListIssue.folders);
    }
    if (states.isEmpty || states.toSet().length != states.length) {
      found.add(SmartListIssue.states);
    }
    bool minutes(int? v) => v == null || (v >= 0 && v <= maxSmartListMinutes);
    final lo = minMinutes;
    final hi = maxMinutes;
    if (!minutes(lo) || !minutes(hi) || (lo != null && hi != null && lo > hi)) {
      found.add(SmartListIssue.minutes);
    }
    final days = publishedWithinDays;
    if (days != null && (days < 1 || days > maxSmartListWithinDays)) {
      found.add(SmartListIssue.publishedWithinDays);
    }
    bool wordsOk(List<String> list) =>
        list.length <= maxSmartListWords &&
        list.every(
          (w) =>
              w.trim().isNotEmpty &&
              w.runes.length <= maxSmartListWordLength &&
              !_control.hasMatch(w),
        );
    if (!wordsOk(includeWords) || !wordsOk(excludeWords)) {
      found.add(SmartListIssue.words);
    }
    if (utf8.encode(jsonEncode(toJson())).length >
        maxSmartListDefinitionBytes) {
      found.add(SmartListIssue.tooLarge);
    }
    final cap = limit;
    if (cap != null && (cap < 1 || cap > maxSmartListLimit)) {
      found.add(SmartListIssue.limit);
    }
    final kept = keep;
    if ((kept != null && (kept < 1 || kept > maxSmartListKeep)) ||
        (autoDownload && kept == null)) {
      found.add(SmartListIssue.keep);
    }
    return found;
  }

  /// The wire shape (the 14 keys, nulls explicit, plus `folders` only when
  /// there is at least one folder).
  Map<String, Object?> toJson() => {
    'podcasts': podcasts,
    if (folders.isNotEmpty) 'folders': folders,
    'states': [for (final s in states) s.token],
    'downloaded_only': downloadedOnly,
    'include_archived': includeArchived,
    'min_minutes': minMinutes,
    'max_minutes': maxMinutes,
    'published_within_days': publishedWithinDays,
    'include_words': includeWords,
    'exclude_words': excludeWords,
    'sort': sort.name,
    'limit': limit,
    'auto_download': autoDownload,
    'keep': keep,
    'notify_new': notifyNew,
  };

  /// Reads the wire shape. Unknown keys are ignored (a newer app may add
  /// some); null when a known key is missing or has the wrong type or an
  /// unknown enum value. Does not check the limits: see [issues].
  static SmartListDefinition? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      List<String> strings(Object? v) => [
        for (final s in v! as List<Object?>) s! as String,
      ];
      int? number(String key) {
        if (!json.containsKey(key)) throw const FormatException();
        return json[key] as int?;
      }

      bool flag(String key) => json[key]! as bool;
      if (!json.containsKey('podcasts') || !json.containsKey('limit')) {
        return null;
      }
      final states = <SmartListState>[
        for (final s in json['states']! as List<Object?>)
          SmartListState.fromToken(s) ?? (throw const FormatException()),
      ];
      return SmartListDefinition(
        podcasts: json['podcasts'] == null ? null : strings(json['podcasts']),
        folders: json.containsKey('folders') ? strings(json['folders']) : [],
        states: states,
        downloadedOnly: flag('downloaded_only'),
        includeArchived: flag('include_archived'),
        minMinutes: number('min_minutes'),
        maxMinutes: number('max_minutes'),
        publishedWithinDays: number('published_within_days'),
        includeWords: strings(json['include_words']),
        excludeWords: strings(json['exclude_words']),
        sort:
            SmartListSort.fromToken(json['sort']) ??
            (throw const FormatException()),
        limit: number('limit'),
        autoDownload: flag('auto_download'),
        keep: number('keep'),
        notifyNew: flag('notify_new'),
      );
    } on Object {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SmartListDefinition && _same(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll([
    podcasts?.join('\n'),
    folders.join(','),
    states.join(','),
    downloadedOnly,
    includeArchived,
    minMinutes,
    maxMinutes,
    publishedWithinDays,
    includeWords.join('\n'),
    excludeWords.join('\n'),
    sort,
    limit,
    autoDownload,
    keep,
    notifyNew,
  ]);

  static bool _same(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          [for (var i = 0; i < a.length; i++) _same(a[i], b[i])]
              .every((x) => x);
    }
    return a == b;
  }
}

/// A saved smart list.
class SmartList {
  const SmartList({
    required this.id,
    required this.name,
    required this.colour,
    required this.definition,
    this.removed = false,
  });

  /// UUID v4 in lower-case canonical form (see [newSmartListId]).
  final String id;
  final String name;
  final SmartListColour colour;
  final SmartListDefinition definition;

  /// The tombstone of a deleted list.
  final bool removed;

  /// The problems of the list (empty when the server would accept it).
  Set<SmartListIssue> get issues => {
    if (!isCanonicalUuid(id)) SmartListIssue.id,
    if (name.runes.isEmpty ||
        name.runes.length > maxSmartListNameLength ||
        name.trim().isEmpty ||
        hasControlCharacter(name))
      SmartListIssue.name,
    ...definition.issues,
  };

  bool get isValid => issues.isEmpty;

  SmartList copyWith({
    String? name,
    SmartListColour? colour,
    SmartListDefinition? definition,
    bool? removed,
  }) => SmartList(
    id: id,
    name: name ?? this.name,
    colour: colour ?? this.colour,
    definition: definition ?? this.definition,
    removed: removed ?? this.removed,
  );

  @override
  bool operator ==(Object other) =>
      other is SmartList &&
      other.id == id &&
      other.name == name &&
      other.colour == colour &&
      other.definition == definition &&
      other.removed == removed;

  @override
  int get hashCode => Object.hash(id, name, colour, definition, removed);

  @override
  String toString() => 'SmartList($id, $name)';
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

// Go's unicode.IsControl: C0 and C1.
final _control = RegExp(r'[\u0000-\u001f\u007f-\u009f]');

/// Whether [id] is a lower-case canonical UUID (the shape of every
/// client-made id: smart lists, bookmarks, folders).
bool isCanonicalUuid(String id) => _uuid.hasMatch(id);

/// Whether [text] has a character Go's `unicode.IsControl` says is one (C0 and
/// C1), which the server refuses in names.
bool hasControlCharacter(String text) => _control.hasMatch(text);

// Space and control characters the server refuses in a feed URL.
final _urlForbidden = RegExp(r'[\s\u0000-\u001f\u007f-\u009f]');

// The plain `validFeedURL` of the server: ASCII space, C0, DEL and C1 only.
final _urlForbiddenAscii = RegExp(r'[\u0000-\u0020\u007f-\u009f]');

/// A new random UUID v4, lower case.
String newSmartListId([Random? random]) {
  final r = random ?? Random.secure();
  final bytes = [for (var i = 0; i < 16; i++) r.nextInt(256)];
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
  return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-'
      '${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-'
      '${hex.sublist(10).join()}';
}

/// Whether the server accepts [url] as a feed URL of a list: http or https,
/// a host, no credentials (not even an empty `@`), no white space or control
/// character, no percent escape Go's `url.Parse` refuses, at most 2048 bytes.
/// That is the server's `validHistoryURL` (history, statistics, smart lists).
/// With [plain] it is the server's `validFeedURL` (the other kinds): only the
/// ASCII space and the C0, DEL and C1 controls are refused, so a non-breaking
/// space is fine.
bool isSyncableFeedUrl(String url, {bool plain = false}) {
  if (url.isEmpty ||
      _utf8Length(url) > 2048 ||
      (plain ? _urlForbiddenAscii : _urlForbidden).hasMatch(url)) {
    return false;
  }
  if (!hasGoValidEscapes(url)) return false;
  final authority = RegExp(r'^[^:/?#]+://([^/?#]*)').firstMatch(url)?.group(1);
  if (authority != null && authority.contains('@')) return false;
  final uri = Uri.tryParse(url);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

/// Whether [url] passes the percent-escape rules of Go's `url.Parse`: every
/// `%` is followed by two hex digits, and in the host only `%25` and escapes
/// of bytes from 0x80 on (UTF-8) are allowed (a bracketed IPv6 zone excepted).
bool hasGoValidEscapes(String url) {
  // Go's url.Parse checks escapes in the host, path and fragment but keeps
  // the raw query as it is, so the query is left out of the check.
  final q = url.indexOf('?');
  final h = url.indexOf('#');
  final checked = q < 0 || (h >= 0 && h < q)
      ? url
      : url.substring(0, q) + (h > q ? url.substring(h) : '');
  if (_badEscape.hasMatch(checked)) return false;
  final host = RegExp(r'^[^:/?#]+://([^/?#]*)').firstMatch(url)?.group(1);
  if (host != null && !host.startsWith('[')) {
    // Go: an escape in the host whose first hex digit is below 8 is refused,
    // except "%25".
    for (final m in RegExp(r'%([0-9a-fA-F])([0-9a-fA-F])').allMatches(host)) {
      if (int.parse(m.group(1)!, radix: 16) < 8 &&
          m.group(0)!.toLowerCase() != '%25') {
        return false;
      }
    }
  }
  return true;
}

final _badEscape = RegExp(r'%(?![0-9a-fA-F]{2})');

int _utf8Length(String s) {
  var n = 0;
  for (final r in s.runes) {
    n += r < 0x80
        ? 1
        : r < 0x800
        ? 2
        : r < 0x10000
        ? 3
        : 4;
  }
  return n;
}

// --- evaluation --------------------------------------------------------------

/// An episode with the podcast it belongs to (the title shown depends on it).
class SmartListEpisode {
  const SmartListEpisode(this.podcast, this.episode);

  final Podcast podcast;
  final Episode episode;

  EpisodeRef get ref => EpisodeRef(podcast.feedUrl, episode.guid);
}

const _foldFrom =
    'àáâãäåçèéêëìíîïñòóôõöùúûüýÿāăąćĉċčďēĕėęěĝğġģĥĩīĭįĵķĺļľńņňōŏőŕŗřśŝşšţťũūŭůűųŵŷźżž';
const _foldTo =
    'aaaaaaceeeeiiiinooooouuuuyyaaaccccdeeeeegggghiiiijklllnnnooorrrssssttuuuuuuwyzzz';
const _foldExtra = {
  'đ': 'd',
  'ħ': 'h',
  'ł': 'l',
  'ø': 'o',
  'ŧ': 't',
  'ı': 'i',
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
};

final Map<String, String> _fold = () {
  final from = _foldFrom.runes.map(String.fromCharCode).toList();
  final to = _foldTo.runes.map(String.fromCharCode).toList();
  assert(from.length == to.length);
  return {for (var i = 0; i < from.length; i++) from[i]: to[i], ..._foldExtra};
}();

/// [text] in lower case without diacritics (Latin letters), for matching
/// words: `Árbol`, `Arbol` and a decomposed `A` + U+0301 fold to the same
/// text.
String foldForMatching(String text) {
  final lower = text.toLowerCase();
  final out = StringBuffer();
  for (final r in lower.runes) {
    // Combining marks: decomposed accents fold like precomposed ones.
    if (r >= 0x0300 && r <= 0x036f) continue;
    final ch = String.fromCharCode(r);
    out.write(_fold[ch] ?? ch);
  }
  return out.toString();
}

/// The episodes of [definition], in order.
///
/// [episodes] are the candidates (the subscribed podcasts' episodes);
/// [states] their listening state by [EpisodeRef] (no entry: never touched),
/// [archived] the archived ones, [downloads] the downloads (only completed
/// ones count), [folderOf] the folder of each podcast (normalized feed URL
/// to the id of an existing folder; a loose podcast has no entry) and [now]
/// the local time for `published_within_days`.
///
/// Rules: the `podcasts` and `folders` filters (neither is all; both is the
/// union; folders alone only those podcasts); any of `states` (unplayed is
/// not played and not started, in progress is started and not played);
/// `downloaded_only`; archived episodes only with `include_archived`; the
/// duration bounds in minutes, inclusive, an unknown duration never passes
/// when a bound is set; published at most `published_within_days` days
/// before [now] (an undated episode never passes when it is set); a title
/// ([displayEpisodeTitle]) that contains any include word and none of the
/// exclude words (case and diacritics ignored, plain substring match); then
/// the sort (ties: publish date, newest first, then GUID, then feed URL;
/// episodes without a date or length last) and the limit.
List<SmartListEpisode> evaluateSmartList(
  SmartListDefinition definition, {
  required Iterable<SmartListEpisode> episodes,
  Map<EpisodeRef, EpisodeState> states = const {},
  Set<EpisodeRef> archived = const {},
  Iterable<EpisodeDownload> downloads = const [],
  Map<String, String> folderOf = const {},
  required DateTime now,
}) {
  final feeds = definition.podcasts == null
      ? null
      : {
          for (final u in definition.podcasts!)
            Uri.tryParse(u) == null
                ? u
                : normalizeFeedUrl(Uri.parse(u)).toString(),
        };
  final chosenFolders = definition.folders.toSet();
  final done = {
    for (final d in downloads)
      if (d.status == DownloadStatus.downloaded) EpisodeRef(d.feedUrl, d.guid),
  };
  final include = [
    for (final w in definition.includeWords)
      if (foldForMatching(w.trim()).isNotEmpty) foldForMatching(w.trim()),
  ];
  final exclude = [
    for (final w in definition.excludeWords)
      if (foldForMatching(w.trim()).isNotEmpty) foldForMatching(w.trim()),
  ];
  final min = definition.minMinutes;
  final max = definition.maxMinutes;
  final days = definition.publishedWithinDays;
  final since = days == null ? null : now.subtract(Duration(days: days));

  bool keeps(SmartListEpisode item) {
    final ref = item.ref;
    if (feeds != null || chosenFolders.isNotEmpty) {
      final url = ref.feedUrl.toString();
      final inFeeds = feeds?.contains(url) ?? false;
      final folder = folderOf[url];
      final inFolders = folder != null && chosenFolders.contains(folder);
      if (!inFeeds && !inFolders) return false;
    }
    final state = states[ref] ?? const EpisodeState();
    final current = state.played
        ? SmartListState.played
        : state.position > Duration.zero
        ? SmartListState.inProgress
        : SmartListState.unplayed;
    if (!definition.states.contains(current)) return false;
    if (definition.downloadedOnly && !done.contains(ref)) return false;
    if (!definition.includeArchived &&
        (archived.contains(ref) || state.archived)) {
      return false;
    }
    final length = item.episode.duration;
    if (min != null || max != null) {
      if (length == null) return false;
      if (min != null && length < Duration(minutes: min)) return false;
      if (max != null && length > Duration(minutes: max)) return false;
    }
    if (since != null) {
      final at = item.episode.publishedAt;
      if (at == null || at.isBefore(since)) return false;
    }
    if (include.isNotEmpty || exclude.isNotEmpty) {
      final title = foldForMatching(
        displayEpisodeTitle(item.podcast.title, item.episode.title),
      );
      if (include.isNotEmpty && !include.any(title.contains)) return false;
      if (exclude.any(title.contains)) return false;
    }
    return true;
  }

  int byDate(DateTime? a, DateTime? b, {required bool newestFirst}) =>
      switch ((a, b)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => newestFirst ? y.compareTo(x) : x.compareTo(y),
      };

  int byLength(Duration? a, Duration? b, {required bool shortestFirst}) =>
      switch ((a, b)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => shortestFirst ? x.compareTo(y) : y.compareTo(x),
      };

  int compare(SmartListEpisode a, SmartListEpisode b) {
    final ea = a.episode;
    final eb = b.episode;
    var c = switch (definition.sort) {
      SmartListSort.newest => byDate(
        ea.publishedAt,
        eb.publishedAt,
        newestFirst: true,
      ),
      SmartListSort.oldest => byDate(
        ea.publishedAt,
        eb.publishedAt,
        newestFirst: false,
      ),
      SmartListSort.shortest => byLength(
        ea.duration,
        eb.duration,
        shortestFirst: true,
      ),
      SmartListSort.longest => byLength(
        ea.duration,
        eb.duration,
        shortestFirst: false,
      ),
    };
    if (c != 0) return c;
    c = byDate(ea.publishedAt, eb.publishedAt, newestFirst: true);
    if (c != 0) return c;
    c = ea.guid.compareTo(eb.guid);
    if (c != 0) return c;
    return a.podcast.feedUrl.toString().compareTo(b.podcast.feedUrl.toString());
  }

  final result = [
    for (final item in episodes)
      if (keeps(item)) item,
  ]..sort(compare);
  final cap = definition.limit;
  return cap == null || result.length <= cap ? result : result.sublist(0, cap);
}

// --- repository ---------------------------------------------------------------

/// Thrown by [SmartListRepository.create] and `update` for a list the server
/// would refuse; nothing is stored.
class InvalidSmartListException implements Exception {
  const InvalidSmartListException(this.issues);

  final Set<SmartListIssue> issues;

  @override
  String toString() => 'InvalidSmartListException($issues)';
}

/// The smart lists of this installation, merged with the other devices of the
/// account by sync (S18). Every write stamps the list and queues it for sync;
/// a deleted list stays as a tombstone.
abstract interface class SmartListRepository {
  /// The lists that were not deleted, by name (case-insensitive) then id;
  /// emits on listen and after every change.
  Stream<List<SmartList>> watchAll();

  /// One list, null when unknown or deleted.
  Future<SmartList?> get(String id);

  /// Stores a new list with a fresh id ([newSmartListId]). The input is
  /// validated as given: throws [InvalidSmartListException] (nothing stored)
  /// when it is not valid. Only a valid list is stored with the name trimmed
  /// and the definition normalized.
  Future<SmartList> create({
    required String name,
    required SmartListColour colour,
    required SmartListDefinition definition,
  });

  /// Replaces name, colour and definition of the list with [list]'s id (same
  /// trimming and normalizing as [create]). Throws
  /// [InvalidSmartListException] when not valid; an unknown or deleted id is
  /// ignored, and so is a list that equals the stored one (no new stamp).
  Future<void> update(SmartList list);

  /// Deletes the list (a tombstone, so the deletion syncs); an unknown or
  /// already deleted id is ignored.
  Future<void> delete(String id);
}
