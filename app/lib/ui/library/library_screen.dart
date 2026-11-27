import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/feed_refresh.dart';
import '../../domain/folder.dart';
import '../../domain/library_view.dart';
import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import 'all_podcasts.dart';
import 'folder_card.dart';
import 'folder_sheets.dart';
import '../opml/opml_flows.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';

/// Pull-to-refresh of Library and Home: refreshes every feed now, whatever
/// the last refresh time, and says how many could not be updated.
Future<void> refreshAllFeeds(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final RefreshSummary summary;
  try {
    summary = await ref.read(feedRefreshControllerProvider).refreshAll();
  } catch (_) {
    return;
  }
  if (summary.failed == 0) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(l10n.refreshFailedFeeds(summary.failed))),
    );
}

/// The Library tab: the user's subscriptions only, as folders or as one
/// searchable, sortable list (Continue listening and the lists are on Home).
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, this.now});

  /// Clock for the header date line and the new-episode dot; defaults to the current time.
  final DateTime Function()? now;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _search = TextEditingController();
  String _query = '';

  DateTime Function()? get now => widget.now ?? ref.read(libraryClockProvider);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The list view: search and sort controls, then the rows (or the line
  /// saying the search found nothing).
  List<Widget> _allPodcasts(PodcastSort sort, List<Podcast> podcasts) {
    final shown = sortPodcasts(
      searchPodcasts(podcasts, _query),
      sort,
      states: ref.watch(folderStatesProvider),
      listened: sort == PodcastSort.mostListened
          ? ref.watch(listenedByPodcastProvider)
          : const {},
    );
    return [
      SliverToBoxAdapter(
        child: AllPodcastsControls(
          controller: _search,
          onQuery: (value) => setState(() => _query = value),
          count: shown.length,
          sort: sort,
        ),
      ),
      if (shown.isEmpty)
        SliverToBoxAdapter(child: AllPodcastsEmpty(query: _query))
      else
        SliverAllPodcastRows(podcasts: shown, now: now),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final subscriptions = ref.watch(subscriptionsProvider);
    final podcasts = subscriptions.value ?? const <Podcast>[];
    final prefs =
        ref.watch(libraryPreferencesProvider).value ??
        const LibraryPreferences();
    final layout = ref.watch(libraryLayoutProvider);
    final hasFolders = layout.folders.isNotEmpty;
    final loading = subscriptions.isLoading && subscriptions.value == null;
    final header = LibraryHeader(date: now?.call() ?? DateTime.now());
    final Widget body;
    if (loading) {
      body = Column(
        children: [
          header,
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    } else if (podcasts.isEmpty && !hasFolders) {
      body = Column(
        children: [
          header,
          Expanded(
            child: _EmptyLibrary(onImport: () => startOpmlImport(context, ref)),
          ),
        ],
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => refreshAllFeeds(context, ref),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: header),
            SliverToBoxAdapter(child: LibraryViewSelector(view: prefs.view)),
            if (prefs.view == LibraryView.all)
              ..._allPodcasts(prefs.sort, podcasts)
            else if (!hasFolders) ...[
              SliverToBoxAdapter(
                child: _SectionHeader(
                  title: l10n.librarySubscriptionsHeader(podcasts.length),
                  trailing: const _NewFolderButton(),
                ),
              ),
              SliverPodcastGrid(podcasts: podcasts, now: now),
            ] else ...[
              SliverToBoxAdapter(
                // The view selector already says "Folders": no title, only
                // the New folder button.
                child: _SectionHeader(
                  key: const ValueKey('folders-header'),
                  trailing: const _NewFolderButton(),
                ),
              ),
              _FolderGrid(entries: layout.folders, now: now),
              if (layout.loose.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: l10n.foldersLooseHeader(layout.loose.length),
                  ),
                ),
                SliverPodcastGrid(podcasts: layout.loose, now: now),
              ],
            ],
          ],
        ),
      );
    }
    return Scaffold(
      body: Stack(
        children: [
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 240,
            child: _TopGlow(),
          ),
          SafeArea(bottom: false, child: body),
        ],
      ),
    );
  }
}

/// Faint radial glow behind the header (dark theme only).
class _TopGlow extends StatelessWidget {
  const _TopGlow();

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).brightness != Brightness.dark) {
      return const SizedBox.shrink();
    }
    final glow = BhcColors.of(context).glow;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.64, -1),
            radius: 1.1,
            colors: [glow.withValues(alpha: 0.13), glow.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

/// Compact library header: the title in the display font and a small
/// localized date line on the same baseline. No rule, no app name.
class LibraryHeader extends StatelessWidget {
  const LibraryHeader({super.key, required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final dateLine = DateFormat.MMMEd(locale).format(date).toUpperCase();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Semantics(
              header: true,
              child: Text(
                l10n.libraryTitle,
                key: const ValueKey('library-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.displayMedium?.copyWith(fontSize: 30),
              ),
            ),
          ),
          const SizedBox(width: BhcSpacing.md),
          Expanded(
            child: Text(
              dateLine,
              key: const ValueKey('library-date-line'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted,
                letterSpacing: 2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _gridColumns = 3;
const _gridGap = 12.0;

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({super.key, this.title, this.trailing});

  /// Null for a row that only holds [trailing], at the end.
  final String? title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      BhcSpacing.edge,
      20,
      trailing == null ? BhcSpacing.edge : BhcSpacing.sm,
      trailing == null ? 12 : 4,
    ),
    child: Row(
      children: [
        Expanded(
          child: title == null
              ? const SizedBox.shrink()
              : Text(title!, style: Theme.of(context).textTheme.titleLarge),
        ),
        ?trailing,
      ],
    ),
  );
}

/// "New folder" next to a section title: asks for a name and creates it.
class _NewFolderButton extends ConsumerWidget {
  const _NewFolderButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return IconButton(
      key: const ValueKey('folder-new'),
      tooltip: l10n.folderNew,
      icon: const Icon(Icons.create_new_folder_outlined),
      onPressed: () async {
        final messenger = ScaffoldMessenger.of(context);
        final name = await showFolderNameDialog(
          context,
          title: l10n.folderNew,
          confirmLabel: l10n.folderCreate,
        );
        if (name == null) return;
        try {
          await ref
              .read(folderRepositoryProvider)
              .create(
                name: name,
                colour: SmartListColour.mist,
                icon: FolderIcon.folder,
              );
        } on Object {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(l10n.folderSaveFailed)));
        }
      },
    );
  }
}

/// The folder cards, two to a row.
class _FolderGrid extends StatelessWidget {
  const _FolderGrid({required this.entries, this.now});

  final List<FolderEntry> entries;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(
      BhcSpacing.edge,
      0,
      BhcSpacing.edge,
      BhcSpacing.sm,
    ),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        final cell = (constraints.crossAxisExtent - _gridGap) / 2;
        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: _gridGap,
            mainAxisSpacing: BhcSpacing.lg,
            mainAxisExtent: cell + FolderCard.textHeight(context),
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => FolderCard(entry: entries[i], now: now),
            childCount: entries.length,
          ),
        );
      },
    ),
  );
}

/// The podcasts as a grid of covers (the library's, and a folder's).
class SliverPodcastGrid extends StatelessWidget {
  const SliverPodcastGrid({super.key, required this.podcasts, this.now});

  final List<Podcast> podcasts;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(
      BhcSpacing.edge,
      0,
      BhcSpacing.edge,
      BhcSpacing.xl,
    ),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        final cell =
            (constraints.crossAxisExtent - _gridGap * (_gridColumns - 1)) /
            _gridColumns;
        final textHeight = MediaQuery.textScalerOf(context).scale(14 * 1.2);
        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _gridColumns,
            crossAxisSpacing: _gridGap,
            mainAxisSpacing: BhcSpacing.lg,
            mainAxisExtent: cell + 8 + textHeight + 2,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => _SubscriptionCell(podcast: podcasts[i], now: now),
            childCount: podcasts.length,
          ),
        );
      },
    ),
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(BhcSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.homeEmptyLibrary,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: BhcSpacing.sm),
            Text(
              l10n.homeEmptyLibraryHint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: BhcColors.of(context).muted,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: BhcSpacing.lg),
            OutlinedButton(
              onPressed: onImport,
              child: Text(l10n.opmlImportAction),
            ),
          ],
        ),
      ),
    );
  }
}

/// One subscription: cover, one-line title, and a dot on the cover corner
/// when the podcast has a new episode. The dot is in the text color, not
/// amber: it marks neither progress nor the primary action (accent rule).
class _SubscriptionCell extends ConsumerWidget {
  const _SubscriptionCell({required this.podcast, this.now});

  final Podcast podcast;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final states = ref.watch(episodeStatesProvider(podcast.feedUrl)).value;
    final isNew =
        states != null &&
        hasNewEpisode(podcast, states, now?.call() ?? DateTime.now());
    return InkWell(
      key: ValueKey(podcast.feedUrl),
      borderRadius: BorderRadius.circular(BhcRadius.row),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
      // The library has no row menu: a long press offers "Move to folder".
      onLongPress: () =>
          unawaited(showMoveToFolderSheet(context, ref, podcast)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => Stack(
              children: [
                CoverImage(
                  url: podcast.imageUrl,
                  size: constraints.maxWidth,
                  radius: BhcRadius.tile,
                ),
                if (isNew)
                  PositionedDirectional(
                    end: 6,
                    top: 6,
                    child: Semantics(
                      label: l10n.libraryNewEpisode,
                      child: Container(
                        key: const ValueKey('new-episode-dot'),
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors.text,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.scaffoldBackgroundColor,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                PositionedDirectional(
                  start: 6,
                  bottom: 6,
                  child: _LoginUnreadableMarker(feedUrl: podcast.feedUrl),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            podcast.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontFamily: BhcType.display,
              fontSize: 14,
              height: 1.2,
              fontWeight: BhcType.medium,
            ),
          ),
        ],
      ),
    );
  }
}

/// A small warning on a library row whose feed was skipped because its saved
/// login cannot be read (the podcast screen explains and offers to sign in).
class _LoginUnreadableMarker extends ConsumerWidget {
  const _LoginUnreadableMarker({required this.feedUrl});

  final Uri feedUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final problem = ref.watch(refreshProblemProvider(feedUrl)).value;
    if (problem != RefreshProblem.loginUnreadable) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return Tooltip(
      message: l10n.libraryLoginUnreadable,
      child: Icon(
        Icons.lock_outline,
        size: 20,
        semanticLabel: l10n.libraryLoginUnreadable,
        color: Theme.of(context).colorScheme.error,
      ),
    );
  }
}
