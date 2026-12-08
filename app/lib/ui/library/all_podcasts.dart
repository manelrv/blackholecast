import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/library_view.dart';
import '../../domain/podcast.dart';
import 'folder_sheets.dart';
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

/// The "Folders | All" selector of the Podcasts section; the choice is kept
/// on the device.
class LibraryViewSelector extends ConsumerWidget {
  const LibraryViewSelector({super.key, required this.view});

  final LibraryView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        0,
      ),
      child: Semantics(
        container: true,
        label: l10n.libraryViewLabel,
        // Full width on a phone, at most 480 dp on wide windows.
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<LibraryView>(
                key: const ValueKey('library-view'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: LibraryView.folders,
                    icon: const Icon(Icons.folder_outlined),
                    label: Text(l10n.libraryViewFolders),
                  ),
                  ButtonSegment(
                    value: LibraryView.all,
                    icon: const Icon(Icons.grid_view_outlined),
                    label: Text(l10n.libraryViewAll),
                  ),
                ],
                selected: {view},
                onSelectionChanged: (choice) => unawaited(
                  ref
                      .read(libraryPreferencesRepositoryProvider)
                      .setView(choice.first),
                ),
              ),
            ),
          ),
        ),
      ),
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
              SortMenuButton<PodcastSort>(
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
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(
                      BhcShapes.of(context).card,
                    ),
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
