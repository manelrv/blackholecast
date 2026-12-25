import 'dart:async';

import 'package:flutter/rendering.dart'
    show SliverConstraints, SliverGridLayout;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'all_podcasts.dart';
import '../../domain/episode_state_repository.dart' show EpisodeState;
import '../../domain/feed_refresh.dart';
import '../../domain/folder.dart';
import '../../domain/library_view.dart';
import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
import 'folder_card.dart';
import 'folder_sheets.dart';
import 'library_section.dart';
import 'login_unreadable_marker.dart';
import '../../l10n/generated/app_localizations.dart';
import '../history/history_content.dart';
import '../my_files/my_files_entry.dart';
import '../opml/opml_flows.dart';
import '../podcast/podcast_screen.dart';
import '../radio/radio_library.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_effects.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/empty_state.dart';
import '../widgets/screen_header.dart';

/// Pull-to-refresh of Library and Home: starts the refresh of every feed and returns
/// at once, so the indicator is released while the refresh keeps running (its
/// progress shows in [RefreshProgressLine]). Does nothing while a refresh-all
/// runs. Says how many feeds could not be updated when it ends.
Future<void> startRefreshAllFeeds(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(feedRefreshControllerProvider);
  if (controller.progress.value != null) return;
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  unawaited(
    controller.refreshAll().then<void>((summary) {
      if (summary.failed == 0) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l10n.refreshFailedFeeds(summary.failed))),
        );
    }, onError: (Object _) {}),
  );
}

/// "Updating 120 of 247": the discreet line above the Library list while a
/// refresh of every feed runs. Announced once when it appears, not on every
/// tick.
class RefreshProgressLine extends ConsumerWidget {
  const RefreshProgressLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(feedRefreshControllerProvider).progress;
    return ValueListenableBuilder<RefreshProgress?>(
      valueListenable: progress,
      builder: (context, value, _) {
        if (value == null) return const SizedBox.shrink();
        final text = AppLocalizations.of(context)
            .refreshProgress(value.done, value.total);
        return Semantics(
          liveRegion: value.done == 0,
          container: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              BhcSpacing.edge,
              0,
              BhcSpacing.edge,
              BhcSpacing.sm,
            ),
            child: Text(
              text,
              key: const ValueKey('refresh-progress'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          ),
        );
      },
    );
  }
}

/// The Library tab: the user's subscriptions, as folders or as one
/// searchable, sortable list (Continue listening and the lists are on Home),
/// the radio stations, or the listening history (the switch under the header).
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

  void _setSection(LibrarySection section) =>
      ref.read(librarySectionProvider.notifier).choose(section);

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
    // The subscriptions re-emit at midnight and on resume (localDayProvider):
    // the date line and dots depend on the day.
    final subscriptions = ref.watch(subscriptionsProvider);
    final podcasts = subscriptions.value ?? const <Podcast>[];
    final prefs =
        ref.watch(libraryPreferencesProvider).value ??
        const LibraryPreferences();
    final layout = ref.watch(libraryLayoutProvider);
    final hasFolders = layout.folders.isNotEmpty;
    final view = prefs.viewFor(hasFolders: hasFolders);
    // The Subscriptions row: the view control next to New folder.
    final subscriptionsHeader = _SectionHeader(
      key: const ValueKey('subscriptions-header'),
      title: l10n.librarySubscriptionsHeader(podcasts.length),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LibraryViewButton(view: view),
          const _NewFolderButton(),
        ],
      ),
    );
    final loading = subscriptions.isLoading && subscriptions.value == null;
    final header = ScreenHeader(
      title: l10n.libraryTitle,
      titleKey: const ValueKey('library-title'),
      date: now?.call() ?? DateTime.now(),
      dateKey: const ValueKey('library-date-line'),
    );
    // Podcasts, Radio or History, the one left open (kept on the device); until it is
    // read the tab shows what a loading library shows, so it never flickers.
    final stored = ref.watch(librarySectionProvider);
    final section = stored.value ?? LibrarySection.podcasts;
    final sectionSwitch = LibrarySectionSwitch(
      section: section,
      onChanged: _setSection,
    );
    final Widget body;
    if (section == LibrarySection.radio) {
      body = RadioLibraryBody(
        leading: [
          SliverToBoxAdapter(child: header),
          SliverToBoxAdapter(child: sectionSwitch),
        ],
      );
    } else if (section == LibrarySection.history) {
      // The History screen's content under the same header and switch. No
      // pull to refresh: that updates the feeds, which this list does not show.
      body = CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: header),
          SliverToBoxAdapter(child: sectionSwitch),
          HistoryContent(clock: now ?? DateTime.now),
          const SliverToBoxAdapter(child: SizedBox(height: BhcSpacing.xl)),
        ],
      );
    } else if (loading || stored.isLoading) {
      body = Column(
        children: [
          header,
          const Expanded(child: CollectionLoading()),
        ],
      );
    } else if (podcasts.isEmpty && !hasFolders) {
      // Scrolls when the stacked switch (large text) leaves no room for the
      // empty state; otherwise it fills the rest, centered, as before.
      body = CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: header),
          SliverToBoxAdapter(child: sectionSwitch),
          const SliverToBoxAdapter(child: MyFilesEntry()),
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.library_music_outlined,
              title: l10n.homeEmptyLibrary,
              hint: l10n.homeEmptyLibraryHint,
              actionLabel: l10n.opmlImportAction,
              onAction: () => startOpmlImport(context, ref),
            ),
          ),
        ],
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => startRefreshAllFeeds(context, ref),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: header),
            const SliverToBoxAdapter(child: RefreshProgressLine()),
            SliverToBoxAdapter(child: sectionSwitch),
            const SliverToBoxAdapter(child: MyFilesEntry()),
            SliverToBoxAdapter(child: subscriptionsHeader),
            if (view == LibraryView.all)
              ..._allPodcasts(prefs.sort, podcasts)
            else if (!hasFolders)
              SliverPodcastGrid(podcasts: podcasts, now: now)
            else ...[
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

/// Faint radial glow behind the header (off in the light theme).
class _TopGlow extends StatelessWidget {
  const _TopGlow();

  @override
  Widget build(BuildContext context) {
    final opacity = BhcEffects.of(context).topGlowOpacity;
    if (opacity <= 0) return const SizedBox.shrink();
    final glow = BhcColors.of(context).glow;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.64, -1),
            radius: 1.1,
            colors: [
              glow.withValues(alpha: opacity),
              glow.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}

const _gridColumns = 3;
const _gridGap = 12.0;

/// Widest a podcast cover and a folder card grow: a wide window shows more
/// columns instead of giant tiles (phones keep their 3 and 2 columns).
const _maxCoverCell = 180.0;
const _maxFolderCell = 360.0;

/// Columns for a grid [width] wide: at least [base], more when cells would
/// grow past [maxCell].
int _columnsFor(double width, int base, double maxCell) {
  final fit = ((width + _gridGap) / (maxCell + _gridGap)).ceil();
  return fit > base ? fit : base;
}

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

/// Square cells with [textHeight] under each: [minColumns] columns, more when
/// the cells would grow past [maxCell].
///
/// The columns come from the grid's width here, in the layout, and not from a
/// `SliverLayoutBuilder` around the grid: that one runs its builder on every
/// scroll offset change (the sliver constraints include it), which rebuilt
/// every cell on screen on every scrolled frame.
class _CoverGridDelegate extends SliverGridDelegate {
  const _CoverGridDelegate({
    required this.minColumns,
    required this.maxCell,
    required this.textHeight,
  });

  final int minColumns;
  final double maxCell;
  final double textHeight;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final columns = _columnsFor(
      constraints.crossAxisExtent,
      minColumns,
      maxCell,
    );
    final cell =
        (constraints.crossAxisExtent - _gridGap * (columns - 1)) / columns;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: _gridGap,
      mainAxisSpacing: BhcSpacing.lg,
      mainAxisExtent: cell + textHeight,
    ).getLayout(constraints);
  }

  @override
  bool shouldRelayout(_CoverGridDelegate oldDelegate) =>
      minColumns != oldDelegate.minColumns ||
      maxCell != oldDelegate.maxCell ||
      textHeight != oldDelegate.textHeight;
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
    sliver: SliverGrid(
      gridDelegate: _CoverGridDelegate(
        minColumns: 2,
        maxCell: _maxFolderCell,
        textHeight: FolderCard.textHeight(context),
      ),
      delegate: SliverChildBuilderDelegate(
        (context, i) => FolderCard(entry: entries[i], now: now),
        childCount: entries.length,
      ),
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
    sliver: SliverGrid(
      gridDelegate: _CoverGridDelegate(
        minColumns: _gridColumns,
        maxCell: _maxCoverCell,
        textHeight: 8 + MediaQuery.textScalerOf(context).scale(14 * 1.2) + 2,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, i) => _SubscriptionCell(podcast: podcasts[i], now: now),
        childCount: podcasts.length,
      ),
    ),
  );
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
    // Only the state of the newest episode matters for the dot: watching the
    // whole per-feed map rebuilt every cell on each position save.
    final newest = newestEpisode(podcast.episodes);
    final newestState = ref.watch(
      episodeStatesProvider(podcast.feedUrl).select(
        (async) => async.hasValue
            ? (async.requireValue[newest?.guid] ?? const EpisodeState())
            : null,
      ),
    );
    final isNew =
        newest != null &&
        newestState != null &&
        newestEpisodeIsNew(newest, newestState, now?.call() ?? DateTime.now());
    return InkWell(
      key: ValueKey(podcast.feedUrl),
      customBorder: BhcShapes.of(context).border(BhcShapes.of(context).row),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
      // The library has no row menu: a long press offers "Move to folder".
      onLongPress: () =>
          unawaited(showMoveToFolderSheet(context, ref, podcast)),
      onSecondaryTap: () =>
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
                  radius: BhcShapes.of(context).tile,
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
                  child: LoginUnreadableMarker(feedUrl: podcast.feedUrl),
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
              fontFamily: BhcTypography.of(context).display,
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
