import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/discover.dart';
import '../../domain/discover_categories.dart';
import '../../domain/discover_ranking.dart';
import '../../domain/network_status.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../add_podcast/search_result_row.dart';
import '../discovery/person_widgets.dart' show DiscoverySectionHeader;
import '../library/library_section.dart' show LibrarySection;
import '../shell/shell_open.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';
import '../widgets/cover_image.dart';
import 'discover_card.dart';
import 'discover_category_screen.dart';
import 'discover_labels.dart';
import 'discover_language_menu.dart';

/// Builds the row of a directory podcast: [reason] says why it is suggested
/// ("For you"), null elsewhere. The host owns what a tap and Follow do.
typedef DiscoverRowBuilder = Widget Function(
  DiscoverPodcast podcast,
  ForYouReason? reason,
);

/// Width from which the body is two columns: the grid at the start, the
/// directory's lists at the end (the Mac window).
const discoverWideWidth = 840.0;

/// Rows a list shows before "See all".
const discoverShelfRows = 3;

/// Covers in the "For you" strip, on a phone and on a wide window.
const _stripCovers = 4;
const _stripCoversWide = 8;

/// Width of the grid from which it has three columns instead of two.
const _threeColumns = 440.0;

/// The Search tab before typing (design `02-explorar-primero`): "For you" as a
/// strip of covers, then "Explore": Radio and the category grid, which come
/// with the app and never wait for the directory; then Trending and New shows
/// in three rows each. Clips and trailers are not here. Everything remote
/// shows from the device cache at once and is refreshed after; nothing here
/// waits for, or slows down, the local search.
class DiscoverShelves extends ConsumerStatefulWidget {
  const DiscoverShelves({
    super.key,
    required this.rowBuilder,
    required this.onOpenPodcast,
  });

  final DiscoverRowBuilder rowBuilder;

  /// Opens the preview of a directory podcast (a cover of the strip).
  final ValueChanged<DiscoverPodcast> onOpenPodcast;

  @override
  ConsumerState<DiscoverShelves> createState() => _DiscoverShelvesState();
}

class _DiscoverShelvesState extends ConsumerState<DiscoverShelves> {
  final _unfolded = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(
      Future.microtask(
        () => ref.read(discoverControllerProvider.notifier).open(),
      ),
    );
  }

  void _toggle(String shelf) => setState(() {
    if (!_unfolded.remove(shelf)) _unfolded.add(shelf);
  });

  /// The quiet "See all" / "See less" button at the end of a heading.
  Widget _seeAll(String id) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        end: BhcSpacing.sm,
        top: BhcSpacing.xl,
      ),
      child: TextButton(
        key: ValueKey('discover-see-all-$id'),
        onPressed: () => _toggle(id),
        child: Text(
          _unfolded.contains(id) ? l10n.discoverSeeLess : l10n.discoverSeeAll,
        ),
      ),
    );
  }

  /// [rows] under a heading, the first [limit] unless unfolded.
  Widget _shelf(
    String id,
    String title,
    String? subtitle,
    List<Widget> rows, {
    int limit = discoverShelfRows,
    bool loading = false,
  }) {
    final l10n = AppLocalizations.of(context);
    final more = rows.length > limit;
    final open = _unfolded.contains(id);
    return Column(
      key: ValueKey('discover-$id'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: DiscoverySectionHeader(title, subtitle: subtitle)),
            if (loading)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  end: BhcSpacing.edge,
                  top: BhcSpacing.xl,
                ),
                child: Semantics(
                  label: l10n.discoverUpdatingSemantics,
                  liveRegion: true,
                  child: const SizedBox.square(
                    key: ValueKey('discover-trending-loading'),
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            if (more) _seeAll(id),
          ],
        ),
        ...(more && !open ? rows.take(limit) : rows),
      ],
    );
  }

  Widget _retry() => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton(
      key: const ValueKey('discover-retry'),
      onPressed: () =>
          unawaited(ref.read(discoverControllerProvider.notifier).retry()),
      child: Text(AppLocalizations.of(context).searchRetry),
    ),
  );

  Widget _status(DiscoverState state, {required bool offline}) {
    final l10n = AppLocalizations.of(context);
    final trending = state.trending;
    final String text;
    var retry = false;
    if (state.refreshing && state.inline) {
      return const SizedBox.shrink(); // the shelf reports it in place
    }
    if (state.refreshing) {
      text = trending == null
          ? l10n.discoverUpdating
          : l10n.discoverUpdatingSaved;
    } else if (state.error != null && trending != null) {
      final age = discoverAge(
        l10n,
        ref.read(discoverRepositoryProvider).age(trending.fetchedAt),
      );
      text = offline
          ? l10n.discoverOfflineSaved(age)
          : l10n.discoverDownSaved(age);
      retry = true;
    } else {
      return const SizedBox.shrink();
    }
    return DiscoverStatusLine(
      text: text,
      textKey: const ValueKey('discover-status'),
      refreshing: state.refreshing,
      semanticsLabel: l10n.discoverUpdatingSemantics,
      retry: retry
          ? TextButton(
              key: const ValueKey('discover-retry'),
              onPressed: () => unawaited(
                ref.read(discoverControllerProvider.notifier).retry(),
              ),
              child: Text(l10n.searchRetry),
            )
          : null,
    );
  }

  /// "For you": a strip of covers; "See all" turns it into the rows with the
  /// reason of each (the strip has no room for it).
  Widget _forYou(DiscoverState state, Set<Uri> followed, bool wide) {
    final l10n = AppLocalizations.of(context);
    final entries = unfollowedForYou(state.forYou, followed);
    if (entries.isEmpty) return const SizedBox.shrink();
    final open = _unfolded.contains('for-you');
    return Column(
      key: const ValueKey('discover-for-you'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: DiscoverySectionHeader(
                l10n.discoverForYou,
                subtitle: l10n.discoverForYouSubtitle,
              ),
            ),
            _seeAll('for-you'),
          ],
        ),
        if (open)
          for (final e in entries)
            KeyedSubtree(
              key: ValueKey('discover-for-you-${e.podcast.feedUrl}'),
              child: widget.rowBuilder(e.podcast, e.reason),
            )
        else
          _strip(entries, wide ? _stripCoversWide : _stripCovers),
      ],
    );
  }

  Widget _strip(List<ForYouEntry> entries, int slots) {
    const gap = BhcSpacing.md;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = (box.maxWidth - gap * (slots - 1)) / slots;
          return Row(
            key: const ValueKey('discover-for-you-strip'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, e) in entries.take(slots).indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                SizedBox(
                  width: width,
                  child: _StripTile(
                    key: ValueKey('discover-for-you-tile-${e.podcast.feedUrl}'),
                    podcast: e.podcast,
                    size: width,
                    onTap: () => widget.onOpenPodcast(e.podcast),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// Radio and the bundled categories (the user's own first): they depend on
  /// nothing remote.
  Widget _explore() {
    final l10n = AppLocalizations.of(context);
    final byFeed = ref.watch(feedCategoriesProvider).value ?? const {};
    final categories = discoverRootCategoriesFor(byFeed.values);
    final open = _unfolded.contains('categories');
    return Column(
      key: const ValueKey('discover-explore'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: DiscoverySectionHeader(
                l10n.discoverExploreTitle,
                subtitle: l10n.discoverExploreSubtitle,
              ),
            ),
            const Padding(
              padding: EdgeInsetsDirectional.only(
                end: BhcSpacing.edge,
                top: BhcSpacing.xl,
              ),
              child: DiscoverLanguageMenu(),
            ),
          ],
        ),
        // The language menu is taller than the header: without this gap the
        // Radio card touches it.
        const SizedBox(height: BhcSpacing.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: LayoutBuilder(
            builder: (context, box) {
              const gap = BhcSpacing.sm;
              final columns = box.maxWidth >= _threeColumns ? 3 : 2;
              final shown = open
                  ? categories.length
                  : math.min(columns * 4, categories.length);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _RadioCard(
                    key: const ValueKey('discover-radio'),
                    onTap: _openRadio,
                  ),
                  const SizedBox(height: gap),
                  // Rows of equal tiles (a Wrap could drop a tile to the next
                  // line on a rounding error).
                  for (var i = 0; i < shown; i += columns) ...[
                    if (i > 0) const SizedBox(height: gap),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var j = 0; j < columns; j++) ...[
                            if (j > 0) const SizedBox(width: gap),
                            Expanded(
                              child: i + j < shown
                                  ? _CategoryTile(
                                      key: ValueKey(
                                        'discover-root-${categories[i + j].id}',
                                      ),
                                      category: categories[i + j],
                                      followed: byFeed.values.any(
                                        categories[i + j].matchesAny,
                                      ),
                                      onTap: () => unawaited(
                                        openDiscoverCategory(
                                          context,
                                          categories[i + j],
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if (categories.length > columns * 4)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        key: const ValueKey('discover-see-all-categories'),
                        onPressed: () => _toggle('categories'),
                        child: Text(
                          open
                              ? l10n.discoverSeeLess
                              : l10n.discoverSeeAllCategories(
                                  categories.length,
                                ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// Radio is a section of the Library: show it there.
  void _openRadio() {
    unawaited(
      ref.read(librarySectionProvider.notifier).choose(LibrarySection.radio),
    );
    ref.read(shellOpenProvider.notifier).show(ShellOpenTab.library);
  }

  Widget _trending(DiscoverState state, Set<Uri> followed) {
    final l10n = AppLocalizations.of(context);
    final trending = state.trending;
    final loading = state.refreshing && state.inline;
    if (trending == null && !loading) return const SizedBox.shrink();
    final title = [
      l10n.discoverTrending,
      if (state.language != null) discoverLanguageName(state.language!),
    ].join(' · ');
    String? subtitle;
    // An empty answer has no age worth showing: the muted line says it.
    if (trending != null && trending.value.isNotEmpty) {
      final age = discoverAge(
        l10n,
        ref.read(discoverRepositoryProvider).age(trending.fetchedAt),
      );
      subtitle = [
        state.error != null
            ? l10n.discoverSavedAgo(age)
            : l10n.discoverUpdatedAgo(age),
        if (!state.hasSubscriptions && state.language != null)
          l10n.discoverTrendingDeviceLanguage,
      ].join(' · ');
    }
    final rows = [
      if (trending != null && trending.value.isEmpty)
        Padding(
          key: const ValueKey('discover-trending-empty'),
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.md,
          ),
          child: Text(
            l10n.discoverTrendingEmpty,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: BhcColors.of(context).muted),
          ),
        ),
      if (trending == null && loading)
        const SearchSkeleton(
          key: ValueKey('discover-trending-skeleton'),
          rows: discoverShelfRows,
        ),
      if (trending != null)
        for (final p in unfollowedPodcasts(trending.value, followed))
          // The rows of the previous language stay, dimmed and inert, until
          // the answer replaces them in place (no animation: nothing to
          // reduce for reduced motion).
          IgnorePointer(
            ignoring: state.trendingCarried,
            child: Opacity(
              opacity: state.trendingCarried ? 0.5 : 1,
              child: KeyedSubtree(
                key: ValueKey('discover-trending-${p.feedUrl}'),
                child: widget.rowBuilder(p, null),
              ),
            ),
          ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return _shelf('trending', title, subtitle, rows, loading: loading);
  }

  /// Podcasts just added to the directory, in the chosen (else the device's)
  /// language, with Follow like any directory row.
  Widget _newShows(DiscoverState state, Set<Uri> followed) {
    final l10n = AppLocalizations.of(context);
    final shows = state.newShows;
    if (shows == null) return const SizedBox.shrink();
    final rows = [
      for (final p in unfollowedPodcasts(shows.value, followed))
        KeyedSubtree(
          key: ValueKey('discover-new-show-${p.feedUrl}'),
          child: widget.rowBuilder(p, null),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return _shelf(
      'new-shows',
      l10n.discoverNewShows,
      l10n.discoverNewShowsSubtitle,
      rows,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(discoverControllerProvider);
    if (!state.opened) return const SizedBox.shrink();
    final followed = {
      for (final p in ref.watch(subscriptionsProvider).value ?? const [])
        normalizeFeedUrl(p.feedUrl),
    };
    final offline = ref.watch(networkTypeProvider).value == NetworkType.none;
    final remote = state.available;
    final noCopy = state.trending == null;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= discoverWideWidth;
        final directory = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (noCopy && state.refreshing && !state.inline)
              const SearchSkeleton(
                key: ValueKey('discover-skeleton'),
                rows: discoverShelfRows,
              )
            else if (noCopy && state.error != null)
              DiscoverCard(
                key: const ValueKey('discover-unavailable'),
                title: offline
                    ? l10n.discoverUnavailableTitle
                    : l10n.discoverDownTitle,
                body: l10n.discoverUnavailableBody,
                actions: [_retry()],
              ),
            _trending(state, followed),
            _newShows(state, followed),
          ],
        );
        final explore = _explore();
        return Column(
          key: const ValueKey('discover-shelves'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (remote) ...[
              _status(state, offline: offline),
              if (!state.hasSubscriptions)
                DiscoverCard(
                  key: const ValueKey('discover-no-subs'),
                  title: l10n.discoverNoSubsTitle,
                  body: l10n.discoverNoSubsBody,
                )
              else
                _forYou(state, followed, wide),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: explore),
                    Expanded(child: directory),
                  ],
                )
              else ...[
                explore,
                directory,
              ],
            ] else
              explore,
          ],
        );
      },
    );
  }
}

/// A cover of the "For you" strip: cover, title (two lines) and author.
class _StripTile extends StatelessWidget {
  const _StripTile({
    super.key,
    required this.podcast,
    required this.size,
    required this.onTap,
  });

  final DiscoverPodcast podcast;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final author = podcast.author?.trim();
    return InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CoverImage(
            url: podcast.imageUrl,
            size: size,
            radius: BhcShapes.of(context).row,
          ),
          const SizedBox(height: BhcSpacing.sm - 2),
          Text(
            podcast.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontFamily: BhcTypography.of(context).display,
              fontWeight: BhcType.medium,
              fontSize: 14,
              height: 1.2,
            ),
          ),
          if (author != null && author.isNotEmpty)
            Text(
              author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: BhcColors.of(context).muted,
              ),
            ),
        ],
      ),
    );
  }
}

/// A raised card with a hairline: the shape of the Radio card and the tiles.
Widget _raised(
  BuildContext context, {
  required VoidCallback onTap,
  required double minHeight,
  required Widget child,
}) {
  final colors = BhcColors.of(context);
  final shape = BhcShapes.of(context).border(
    BhcShapes.of(context).card,
    side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
  );
  return Material(
    color: colors.raised,
    shape: shape,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: child,
      ),
    ),
  );
}

/// Radio, the first and full-width card of the grid: opens Library > Radio.
class _RadioCard extends StatelessWidget {
  const _RadioCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    return _raised(
      context,
      onTap: onTap,
      minHeight: 60,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BhcSpacing.md + 2,
          vertical: BhcSpacing.sm,
        ),
        child: Row(
          children: [
            const Icon(Icons.radio_outlined, size: 22),
            const SizedBox(width: BhcSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.librarySectionRadio,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontWeight: BhcType.medium,
                    ),
                  ),
                  Text(
                    l10n.discoverRadioSubtitle,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: muted),
          ],
        ),
      ),
    );
  }
}

/// A category of the grid: icon (in the text colour for the ones the user's
/// own podcasts are in, muted for the rest) and name; opens its screen.
class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    super.key,
    required this.category,
    required this.followed,
    required this.onTap,
  });

  final DiscoverRootCategory category;
  final bool followed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return _raised(
      context,
      onTap: onTap,
      minHeight: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BhcSpacing.md,
          vertical: BhcSpacing.sm - 2,
        ),
        child: Row(
          children: [
            Icon(
              discoverRootIcon(category),
              size: 22,
              color: followed ? colors.text : colors.muted,
            ),
            const SizedBox(width: BhcSpacing.md - 2),
            Expanded(
              child: Text(
                discoverRootName(l10n, category),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontFamily: BhcTypography.of(context).display,
                  fontWeight: BhcType.medium,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
