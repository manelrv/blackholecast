import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/shortcuts.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../bookmarks/bookmarks_screen.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../library/folder_screen.dart';
import '../lists/smart_list_screen.dart';
import '../player/sleep_timer_sheet.dart';
import '../shell/shell_open.dart';
import '../stats/stats_screen.dart';
import 'search_actions.dart';
import 'search_rows.dart';

/// The actions that answer [query] right now (what the panel and the All view
/// of the Search screen show first): the catalogue of this moment (what is
/// loaded, the smart lists and folders that exist) matched and ranked. Only
/// reads the providers (it is also called from key handlers): a caller that
/// builds watches [searchActionSources] to rebuild when they change.
List<SearchAction> searchActionsFor(
  WidgetRef ref,
  AppLocalizations l10n,
  String query,
) {
  if (query.trim().length < minSearchActionQuery) return const [];
  return matchSearchActions(
    query,
    searchActionCatalogue(
      l10n,
      playing: ref.read(playbackStateProvider).value?.episode != null,
      smartLists: ref.read(smartListsProvider).value ?? const [],
      folders: ref.read(foldersProvider).value ?? const [],
    ),
  );
}

/// Watches what the catalogue depends on (call it in a build).
void searchActionSources(WidgetRef ref) {
  ref
    ..watch(playbackStateProvider.select((s) => s.value?.episode != null))
    ..watch(smartListsProvider)
    ..watch(foldersProvider);
}

IconData searchActionIcon(SearchActionKind kind) => switch (kind) {
  SearchActionKind.settings => Icons.settings_outlined,
  SearchActionKind.importOpml => Icons.file_download_outlined,
  SearchActionKind.exportOpml => Icons.file_upload_outlined,
  SearchActionKind.sleepTimer => Icons.bedtime_outlined,
  SearchActionKind.playerOnly => Icons.picture_in_picture_alt_outlined,
  SearchActionKind.statistics => Icons.bar_chart,
  SearchActionKind.history => Icons.history,
  SearchActionKind.downloads => Icons.download_done,
  SearchActionKind.bookmarks => Icons.bookmark_border,
  SearchActionKind.upNext => Icons.queue_music_outlined,
  SearchActionKind.newEpisodes => Icons.fiber_new_outlined,
  SearchActionKind.smartList => Icons.auto_awesome_outlined,
  SearchActionKind.folder => Icons.folder_outlined,
};

/// The widget key of the row of [action] on the Search screen.
Key searchActionKey(SearchAction action) => ValueKey(
  'search-action-${action.targetId == null ? action.kind.name : '${action.kind.name}-${action.targetId}'}',
);

/// Runs [action] through the paths that already exist: the shortcut
/// dispatcher (navigation, Settings, OPML, New episodes, Up Next), the
/// player-only notifier, the sleep timer sheet, and [shellOpenProvider] for a
/// screen on a destination (History, Statistics, Downloads, Bookmarks, a
/// smart list or folder on the Library).
void runSearchAction(BuildContext context, WidgetRef ref, SearchAction action) {
  void dispatch(ShortcutAction a) =>
      ref.read(shortcutDispatcherProvider).dispatch(a);
  void open(ShellOpenTab tab, WidgetBuilder builder) =>
      ref.read(shellOpenProvider.notifier).open(tab, builder);
  final id = action.targetId;
  switch (action.kind) {
    case SearchActionKind.settings:
      dispatch(ShortcutAction.settings);
    case SearchActionKind.importOpml:
      dispatch(ShortcutAction.importOpml);
    case SearchActionKind.exportOpml:
      dispatch(ShortcutAction.exportOpml);
    case SearchActionKind.upNext:
      dispatch(ShortcutAction.upNext);
    case SearchActionKind.newEpisodes:
      dispatch(ShortcutAction.newEpisodes);
    case SearchActionKind.sleepTimer:
      showSleepTimerSheet(context).ignore();
    case SearchActionKind.playerOnly:
      ref.read(playerOnlyModeProvider.notifier).enter();
    case SearchActionKind.statistics:
      final clock = ref.read(homeClockProvider);
      open(ShellOpenTab.you, (_) => StatsScreen(clock: clock));
    case SearchActionKind.history:
      final clock = ref.read(homeClockProvider);
      open(ShellOpenTab.home, (_) => HistoryScreen(clock: clock));
    case SearchActionKind.downloads:
      open(ShellOpenTab.home, (_) => const DownloadsScreen());
    case SearchActionKind.bookmarks:
      open(ShellOpenTab.home, (_) => const BookmarksScreen());
    case SearchActionKind.smartList:
      if (id != null) {
        open(ShellOpenTab.library, (_) => SmartListScreen(listId: id));
      }
    case SearchActionKind.folder:
      if (id != null) {
        open(ShellOpenTab.library, (_) => FolderScreen(folderId: id));
      }
  }
}

/// A row of the Actions group: an icon in a box, the title.
class SearchActionRow extends StatelessWidget {
  const SearchActionRow({
    super.key,
    required this.action,
    required this.onTap,
    this.highlighted = false,
  });

  final SearchAction action;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) => SearchHitRow(
    leading: SizedBox.square(
      dimension: 40,
      child: Icon(searchActionIcon(action.kind)),
    ),
    title: action.title,
    compact: true,
    highlighted: highlighted,
    onTap: onTap,
  );
}
