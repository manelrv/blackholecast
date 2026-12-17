import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/library_view.dart';
import '../../domain/podcast.dart';
import 'folder_sheets.dart';
import 'login_unreadable_marker.dart';
import '../../l10n/generated/app_localizations.dart';
import '../podcast/podcast_screen.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/empty_state.dart';
import '../widgets/filled_search_field.dart';
import '../widgets/relative_date.dart';
import '../widgets/sort_menu_button.dart';

/// The compact view control of the Subscriptions header row: an icon showing
/// the current view (All or Folders) that opens a two-item menu, All first;
/// the choice is kept on the device.
class LibraryViewButton extends ConsumerWidget {
  const LibraryViewButton({super.key, required this.view});

  final LibraryView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    String name(LibraryView v) => switch (v) {
      LibraryView.all => l10n.libraryViewAll,
      LibraryView.folders => l10n.libraryViewFolders,
    };
    return PopupMenuButton<LibraryView>(
      key: const ValueKey('library-view'),
      tooltip: l10n.libraryViewTooltip(name(view)),
      initialValue: view,
      icon: Icon(
        view == LibraryView.all
            ? Icons.grid_view_outlined
            : Icons.folder_outlined,
      ),
      // 48 dp on every platform (desktop density would shrink the default).
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      onSelected: (choice) => unawaited(
        ref.read(libraryPreferencesRepositoryProvider).setView(choice),
      ),
      itemBuilder: (context) => [
        for (final v in LibraryView.values)
          CheckedPopupMenuItem<LibraryView>(
            value: v,
            checked: v == view,
            child: Text(name(v)),
          ),
      ],
    );
  }
}

String _sortLabel(AppLocalizations l10n, PodcastSort sort) => switch (sort) {
  PodcastSort.latestEpisode => l10n.librarySortLatestEpisode,
  PodcastSort.aToZ => l10n.librarySortAToZ,
  PodcastSort.mostUnplayed => l10n.librarySortMostUnplayed,
  PodcastSort.recentlyAdded => l10n.librarySortRecentlyAdded,
  PodcastSort.mostListened => l10n.librarySortMostListened,
};

/// Search field, podcast count and the sort menu above the all-podcasts list.
class AllPodcastsControls extends ConsumerWidget {
  const AllPodcastsControls({
    super.key,
    required this.controller,
    required this.onQuery,
    required this.count,
    required this.sort,
  });

  final TextEditingController controller;
  final ValueChanged<String> onQuery;
  final int count;
  final PodcastSort sort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Column(
        children: [
          FilledSearchField(
            key: const ValueKey('library-search'),
            controller: controller,
            hint: l10n.librarySearchHint,
            onChanged: onQuery,
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.folderPodcastCount(count),
                  style: theme.textTheme.labelMedium?.copyWith(color: muted),
                ),
              ),
              // Bounded, so a long sort label shortens on a narrow screen
              // with large text instead of overflowing (inbox I44).
              Flexible(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: SortMenuButton<PodcastSort>(
                    key: const ValueKey('library-sort'),
                    options: PodcastSort.values,
                    selected: sort,
                    label: (option) => _sortLabel(l10n, option),
                    onSelected: (choice) => unawaited(
                      ref
                          .read(libraryPreferencesRepositoryProvider)
                          .setSort(choice),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Quiet line shown when the search finds no podcast.
class AllPodcastsEmpty extends StatelessWidget {
  const AllPodcastsEmpty({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) => NoMatchLine(
    AppLocalizations.of(context).librarySearchEmpty(query.trim()),
  );
}

/// The subscriptions as rows: cover, title, the date of the latest episode and
/// the number of unplayed episodes.
class SliverAllPodcastRows extends ConsumerWidget {
  const SliverAllPodcastRows({super.key, required this.podcasts, this.now});

  final List<Podcast> podcasts;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final states = ref.watch(folderStatesProvider);
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
      sliver: SliverList.builder(
        itemCount: podcasts.length,
        itemBuilder: (context, i) => _PodcastRow(
          podcast: podcasts[i],
          unplayed: unplayedEpisodes(podcasts[i], states),
          now: (now ?? DateTime.now)(),
        ),
      ),
    );
  }
}

class _PodcastRow extends ConsumerWidget {
  const _PodcastRow({
    required this.podcast,
    required this.unplayed,
    required this.now,
  });

  final Podcast podcast;
  final int unplayed;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final latest = latestEpisodeAt(podcast);
    final subtitle = latest == null
        ? l10n.libraryRowNoEpisodes
        : l10n.libraryRowLatest(relativeDate(l10n, locale, latest, now));
    return InkWell(
      key: ValueKey('all-podcast-${podcast.feedUrl}'),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
      // Same as the grid: a long press offers "Move to folder".
      onLongPress: () =>
          unawaited(showMoveToFolderSheet(context, ref, podcast)),
      onSecondaryTap: () =>
          unawaited(showMoveToFolderSheet(context, ref, podcast)),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BhcSpacing.edge,
          vertical: 8,
        ),
        child: Row(
          children: [
            CoverImage(
              url: podcast.imageUrl,
              size: 56,
              radius: BhcShapes.of(context).tile,
            ),
            const SizedBox(width: BhcSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    podcast.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontSize: 15,
                      fontWeight: BhcType.medium,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            // Same cue as the grid tile: the saved login cannot be read.
            LoginUnreadableMarker(feedUrl: podcast.feedUrl),
            if (unplayed > 0) ...[
              const SizedBox(width: BhcSpacing.sm),
              Semantics(
                label: l10n.libraryRowUnplayed(unplayed),
                excludeSemantics: true,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BhcShapes.of(context).decoration(
                    BhcShapes.of(context).card,
                    color: theme.colorScheme.surfaceContainerHigh,
                  ),
                  child: Text(
                    '$unplayed',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
