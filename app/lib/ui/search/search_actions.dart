/// The Actions group of unified search (T3 of `odd/tasks/unified-search.md`,
/// S6): app actions and places the listener can type their way to, ranked.
///
/// This file is pure (no widgets): [searchActionCatalogue] lists what exists
/// right now and [matchSearchActions] ranks it for a query.
library;

import '../../domain/folder.dart';
import '../../domain/library_view.dart' show foldForSearch;
import '../../domain/smart_list.dart';
import '../../l10n/generated/app_localizations.dart';

/// What an action does. Dynamic kinds carry the id of their target.
enum SearchActionKind {
  settings,
  importOpml,
  exportOpml,
  sleepTimer,
  playerOnly,
  statistics,
  history,
  downloads,
  bookmarks,
  upNext,
  newEpisodes,
  smartList,
  folder,
}

/// One entry of the Actions group.
class SearchAction {
  const SearchAction({
    required this.kind,
    required this.title,
    this.keywords = const [],
    this.targetId,
  });

  final SearchActionKind kind;

  /// What the row shows (localized).
  final String title;

  /// Extra words that find it, in every language (matching ignores accents
  /// and case).
  final List<String> keywords;

  /// The smart list or folder this opens ([SearchActionKind.smartList] and
  /// [SearchActionKind.folder] only).
  final String? targetId;
}

/// The most actions the panel and the All view show.
const maxSearchActions = 4;

/// The fewest characters of a query that look for actions (one letter would
/// match half the catalogue).
const minSearchActionQuery = 2;

/// Words that find each fixed action, in en, es and ca together: the title of
/// the interface language is matched too.
const Map<SearchActionKind, List<String>> searchActionKeywords = {
  SearchActionKind.settings: [
    'settings',
    'preferences',
    'options',
    'ajustes',
    'preferencias',
    'configuración',
    'opciones',
    'ajustaments',
    'preferències',
    'configuració',
    'opcions',
  ],
  SearchActionKind.importOpml: [
    'import',
    'opml',
    'importar',
    'importa',
    'subscriptions',
    'suscripciones',
    'subscripcions',
  ],
  SearchActionKind.exportOpml: [
    'export',
    'opml',
    'exportar',
    'exporta',
    'backup',
    'copia de seguridad',
    'còpia de seguretat',
  ],
  SearchActionKind.sleepTimer: [
    'sleep',
    'timer',
    'temporizador',
    'dormir',
    'temporitzador',
    'adormir-se',
  ],
  SearchActionKind.playerOnly: [
    'player only',
    'mini',
    'mini player',
    'solo reproductor',
    'només reproductor',
    'miniplayer',
  ],
  SearchActionKind.statistics: [
    'statistics',
    'stats',
    'estadísticas',
    'estadístiques',
    'listening time',
  ],
  SearchActionKind.history: ['history', 'historial', 'historic', 'històric'],
  SearchActionKind.downloads: [
    'downloads',
    'descargas',
    'descàrregues',
    'offline',
  ],
  SearchActionKind.bookmarks: ['bookmarks', 'marcadores', 'marcadors'],
  SearchActionKind.upNext: ['up next', 'queue', 'cola', 'cua'],
  SearchActionKind.newEpisodes: [
    'new episodes',
    'nuevos episodios',
    'nous episodis',
    'latest',
    'novedades',
    'novetats',
  ],
};

/// What exists now: the fixed actions (the two that need playback only when
/// [playing]), then each smart list ("List: name") and each folder
/// ("Folder: name").
List<SearchAction> searchActionCatalogue(
  AppLocalizations l10n, {
  required bool playing,
  Iterable<SmartList> smartLists = const [],
  Iterable<Folder> folders = const [],
}) {
  SearchAction fixed(SearchActionKind kind, String title) => SearchAction(
    kind: kind,
    title: title,
    keywords: searchActionKeywords[kind] ?? const [],
  );
  return [
    fixed(SearchActionKind.settings, l10n.settingsTitle),
    fixed(SearchActionKind.importOpml, l10n.opmlImportAction),
    fixed(SearchActionKind.exportOpml, l10n.settingsExportOpml),
    if (playing) fixed(SearchActionKind.sleepTimer, l10n.playerSleepTimer),
    if (playing) fixed(SearchActionKind.playerOnly, l10n.shellPlayerOnlyEnter),
    fixed(SearchActionKind.statistics, l10n.statsTitle),
    fixed(SearchActionKind.history, l10n.historyTitle),
    fixed(SearchActionKind.downloads, l10n.downloadsTitle),
    fixed(SearchActionKind.bookmarks, l10n.bookmarksTitle),
    fixed(SearchActionKind.upNext, l10n.shortcutUpNext),
    fixed(SearchActionKind.newEpisodes, l10n.shortcutNewEpisodes),
    for (final list in smartLists)
      if (!list.removed)
        SearchAction(
          kind: SearchActionKind.smartList,
          title: l10n.searchActionList(list.name),
          targetId: list.id,
        ),
    for (final folder in folders)
      if (!folder.removed)
        SearchAction(
          kind: SearchActionKind.folder,
          title: l10n.searchActionFolder(folder.name),
          targetId: folder.id,
        ),
  ];
}

List<String> _words(String folded) => [
  for (final w in folded.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)))
    if (w.isNotEmpty) w,
];

/// How well [action] answers [query] (already folded, split in [words]);
/// null when it does not. Lower is better: 0 the title starts with the text,
/// 1 a keyword does, 2 each typed word starts a word of the title or the
/// keywords, 3 the text is somewhere inside them.
int? _rank(SearchAction action, String query, List<String> words) {
  final title = foldForSearch(action.title);
  final keywords = [for (final k in action.keywords) foldForSearch(k)];
  if (title.startsWith(query)) return 0;
  if (keywords.any((k) => k.startsWith(query))) return 1;
  final pool = {..._words(title), for (final k in keywords) ..._words(k)};
  if (words.every((w) => pool.any((p) => p.startsWith(w)))) return 2;
  if (title.contains(query) || keywords.any((k) => k.contains(query))) {
    return 3;
  }
  return null;
}

/// The actions of [catalogue] that answer [query], best first (equal
/// answers keep the catalogue order), at most [limit].
List<SearchAction> matchSearchActions(
  String query,
  List<SearchAction> catalogue, {
  int limit = maxSearchActions,
}) {
  final folded = foldForSearch(query.trim());
  if (folded.length < minSearchActionQuery) return const [];
  final words = _words(folded);
  if (words.isEmpty) return const [];
  final ranked = <(int, int, SearchAction)>[];
  for (final (i, action) in catalogue.indexed) {
    final rank = _rank(action, folded, words);
    if (rank != null) ranked.add((rank, i, action));
  }
  ranked.sort((a, b) {
    final r = a.$1.compareTo(b.$1);
    return r != 0 ? r : a.$2.compareTo(b.$2);
  });
  return [for (final r in ranked.take(limit)) r.$3];
}
