import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/discover.dart';
import '../../domain/discover_ranking.dart';
import '../../domain/network_status.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../../state/providers.dart';
import '../add_podcast/search_result_row.dart';
import '../discovery/person_widgets.dart' show DiscoverySectionHeader;
import '../discovery/soundbite_section.dart';
import '../episode/episode_actions_menu.dart';
import '../episode/episode_detail_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/format_duration.dart';
import 'discover_labels.dart';

/// Builds the row of a directory podcast: [reason] says why it is suggested
/// ("For you"), null elsewhere. The host owns what a tap and Follow do.
typedef DiscoverRowBuilder = Widget Function(
  DiscoverPodcast podcast,
  ForYouReason? reason,
);

/// Width from which the shelves sit side by side (the Mac window).
const discoverWideWidth = 840.0;

/// Rows a shelf shows before "See all".
const discoverShelfRows = 4;

/// The Search tab before typing (D22 phase 4, design `04-mezcla`): language
/// and category choices, then "For you", "Trending", "New shows", "Featured
/// clips" and "Trailers". Everything remote shows from the device cache at once and is
/// refreshed after; nothing here waits for, or slows down, the local search.
class DiscoverShelves extends ConsumerStatefulWidget {
  const DiscoverShelves({super.key, required this.rowBuilder});

  final DiscoverRowBuilder rowBuilder;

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

  /// [rows] under a heading, the first [limit] unless unfolded.
  Widget _shelf(
    String id,
    String title,
    String? subtitle,
    List<Widget> rows, {
    int limit = discoverShelfRows,
    Widget? belowTitle,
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
            if (more)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  end: BhcSpacing.sm,
                  top: BhcSpacing.xl,
                ),
                child: TextButton(
                  key: ValueKey('discover-see-all-$id'),
                  onPressed: () => _toggle(id),
                  child: Text(
                    open ? l10n.discoverSeeLess : l10n.discoverSeeAll,
                  ),
                ),
              ),
          ],
        ),
        ?belowTitle,
        ...(more && !open ? rows.take(limit) : rows),
      ],
    );
  }

  Widget _card(String key, String title, String body, {Widget? action}) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        0,
      ),
      child: Container(
        key: ValueKey(key),
        padding: const EdgeInsets.all(BhcSpacing.lg),
        decoration: BhcShapes.of(context).decoration(
          BhcShapes.of(context).card,
          color: theme.colorScheme.surfaceContainerLow,
          side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: BhcSpacing.xs),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
            ),
            ?action,
          ],
        ),
      ),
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

  Widget _choices(DiscoverState state) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(discoverControllerProvider.notifier);
    if (state.languages.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Semantics(
        container: true,
        label: l10n.discoverLanguageLabel,
        child: SegmentedButton<String>(
          key: const ValueKey('discover-languages'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: '',
              label: Text(
                l10n.discoverLanguageAll,
                key: const ValueKey('discover-language-all'),
              ),
            ),
            for (final code in state.languages)
              ButtonSegment(
                value: code,
                label: Text(
                  discoverLanguageName(code),
                  key: ValueKey('discover-language-$code'),
                ),
              ),
          ],
          selected: {state.language ?? ''},
          onSelectionChanged: (v) => unawaited(
            controller.selectLanguage(v.single.isEmpty ? null : v.single),
          ),
        ),
      ),
    );
  }

  /// The category chips (the library's own categories first), null when the
  /// directory has none to offer. They filter Trending only, so they live in
  /// its shelf.
  Widget? _categoryChips(DiscoverState state) {
    final mine = <String>{
      for (final names
          in (ref.watch(feedCategoriesProvider).value ?? const {}).values)
        for (final n in names) n.toLowerCase(),
    };
    bool relevant(DiscoverCategory c) => {
      c.name.toLowerCase(),
      ...c.name.toLowerCase().split('-'),
    }.any(mine.contains);
    final categories = [
      ...state.categories.where(relevant),
      ...state.categories.where((c) => !relevant(c)),
    ].take(24).toList();
    if (categories.isEmpty) return null;
    return _CategoryChips(
      categories: categories,
      selected: state.category,
      onSelected: (id) => unawaited(
        ref.read(discoverControllerProvider.notifier).selectCategory(id),
      ),
    );
  }

  Widget _status(DiscoverState state, {required bool offline}) {
    final l10n = AppLocalizations.of(context);
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: BhcColors.of(context).muted);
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
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.sm,
      ),
      child: Semantics(
        liveRegion: true,
        label: state.refreshing ? l10n.discoverUpdatingSemantics : null,
        child: Row(
          children: [
            if (state.refreshing) ...[
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: BhcSpacing.md),
            ],
            Expanded(
              child: Text(
                text,
                key: const ValueKey('discover-status'),
                style: muted,
              ),
            ),
            if (retry)
              TextButton(
                key: const ValueKey('discover-retry'),
                onPressed: () => unawaited(
                  ref.read(discoverControllerProvider.notifier).retry(),
                ),
                child: Text(l10n.searchRetry),
              ),
          ],
        ),
      ),
    );
  }

  Widget _forYou(DiscoverState state, Set<Uri> followed) {
    final l10n = AppLocalizations.of(context);
    final entries = unfollowedForYou(state.forYou, followed);
    if (entries.isEmpty) return const SizedBox.shrink();
    return _shelf('for-you', l10n.discoverForYou, null, [
      for (final e in entries)
        KeyedSubtree(
          key: ValueKey('discover-for-you-${e.podcast.feedUrl}'),
          child: widget.rowBuilder(e.podcast, e.reason),
        ),
    ]);
  }

  Widget _trending(DiscoverState state, Set<Uri> followed) {
    final l10n = AppLocalizations.of(context);
    final trending = state.trending;
    final chips = _categoryChips(state);
    // With a category chosen the shelf stays even without a copy (a failed
    // ask), so the chips can bring the user back.
    final loading = state.refreshing && state.inline;
    if (trending == null &&
        (chips == null ||
            (state.category == null && !loading && state.error == null))) {
      return const SizedBox.shrink();
    }
    final selected = state.categories
        .where((c) => c.id == state.category)
        .firstOrNull;
    final title = [
      l10n.discoverTrending,
      if (state.language != null) discoverLanguageName(state.language!),
      if (selected != null)
        discoverCategoryName(selected.name, l10n.localeName),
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
          // The rows of the previous selection stay, dimmed and inert, until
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
    // An empty shelf is hidden, unless its chips are the way out of it.
    if (rows.isEmpty && chips == null) return const SizedBox.shrink();
    return _shelf(
      'trending',
      title,
      subtitle,
      rows,
      belowTitle: chips,
      loading: loading,
    );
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

  Widget _highlights(List<Podcast> subscriptions) {
    final l10n = AppLocalizations.of(context);
    final entries = ref.watch(recentSoundbitesProvider).value ?? const [];
    final cards = <Widget>[];
    for (final entry in entries) {
      final podcast = followedPodcast(subscriptions, entry.feedUrl);
      final episode = podcast?.episodes
          .where((e) => e.guid == entry.guid)
          .firstOrNull;
      if (podcast == null || episode == null) continue;
      cards.add(
        Padding(
          key: ValueKey('discover-clip-${podcast.feedUrl}-${episode.guid}'),
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            0,
            BhcSpacing.edge,
            BhcSpacing.md,
          ),
          child: SoundbiteCard(
            index: cards.length,
            podcast: podcast,
            episode: episode,
            clip: entry.soundbite,
            // A clip without a title is named after its episode.
            source: entry.soundbite.title == null
                ? podcast.title
                : '${podcast.title} · ${episode.title}',
            onOpen: () =>
                unawaited(openEpisodeDetail(context, podcast, episode)),
          ),
        ),
      );
    }
    if (cards.isEmpty) return const SizedBox.shrink();
    return _shelf(
      'highlights',
      l10n.discoverHighlights,
      l10n.discoverHighlightsSubtitle,
      cards,
      limit: 2,
    );
  }

  Widget _trailers(List<Podcast> subscriptions) {
    final l10n = AppLocalizations.of(context);
    final trailers =
        <({Podcast podcast, Episode episode})>[
          for (final p in subscriptions)
            for (final e in p.episodes)
              if (e.type == EpisodeType.trailer) (podcast: p, episode: e),
        ]..sort((a, b) {
          final x = a.episode.publishedAt;
          final y = b.episode.publishedAt;
          return x == null && y == null
              ? 0
              : x == null
              ? 1
              : y == null
              ? -1
              : y.compareTo(x);
        });
    if (trailers.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    return _shelf(
      'trailers',
      l10n.discoverTrailers,
      l10n.discoverTrailersSubtitle,
      [
        for (final t in trailers.take(10))
          EpisodeMenuRegion(
            key: ValueKey(
              'discover-trailer-${t.podcast.feedUrl}-${t.episode.guid}',
            ),
            podcast: t.podcast,
            episode: t.episode,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: BhcSpacing.edge,
              ),
              leading: CoverImage(
                url: t.episode.imageUrl ?? t.podcast.imageUrl,
                size: 48,
                radius: BhcShapes.of(context).row,
              ),
              title: Text(
                t.episode.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  l10n.discoverTrailerOf(t.podcast.title),
                  if (t.episode.duration != null &&
                      t.episode.duration! > Duration.zero)
                    formatDuration(t.episode.duration!),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
              onTap: () =>
                  unawaited(openEpisodeDetail(context, t.podcast, t.episode)),
            ),
          ),
      ],
      limit: 3,
    );
  }

  /// [left] and [right] side by side when the window is wide, else stacked.
  Widget _pair(bool wide, Widget left, Widget right) {
    if (!wide) return Column(children: [left, right]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: left),
        Expanded(child: right),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(discoverControllerProvider);
    if (!state.opened) return const SizedBox.shrink();
    final subscriptions = ref.watch(subscriptionsProvider).value ?? const [];
    final followed = {
      for (final p in subscriptions) normalizeFeedUrl(p.feedUrl),
    };
    final offline = ref.watch(networkTypeProvider).value == NetworkType.none;
    final remote = state.available;
    final noCopy = state.trending == null;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= discoverWideWidth;
        return Column(
          key: const ValueKey('discover-shelves'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (remote) ...[
              _choices(state),
              _status(state, offline: offline),
              if (!state.hasSubscriptions)
                _card(
                  'discover-no-subs',
                  l10n.discoverNoSubsTitle,
                  l10n.discoverNoSubsBody,
                ),
              if (noCopy && state.refreshing && !state.inline)
                const SearchSkeleton(
                  key: ValueKey('discover-skeleton'),
                  rows: 3,
                )
              else if (noCopy && state.error != null)
                _card(
                  'discover-unavailable',
                  offline
                      ? l10n.discoverUnavailableTitle
                      : l10n.discoverDownTitle,
                  l10n.discoverUnavailableBody,
                  action: _retry(),
                ),
              _pair(wide, _forYou(state, followed), _trending(state, followed)),
              _pair(
                wide,
                _newShows(state, followed),
                _highlights(subscriptions),
              ),
            ] else
              _highlights(subscriptions),
            _trailers(subscriptions),
          ],
        );
      },
    );
  }
}

/// The row of category chips: one choice, All first. The selected chip is
/// kept in view when the selection changes.
class _CategoryChips extends StatefulWidget {
  const _CategoryChips({
    required this.categories,
    required this.selected,
    required this.onSelected,
  });

  final List<DiscoverCategory> categories;
  final int? selected;
  final ValueChanged<int?> onSelected;

  @override
  State<_CategoryChips> createState() => _CategoryChipsState();
}

class _CategoryChipsState extends State<_CategoryChips> {
  final _keys = <int?, GlobalKey>{};

  GlobalKey _keyOf(int? id) => _keys.putIfAbsent(id, GlobalKey.new);

  @override
  void didUpdateWidget(_CategoryChips old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _keys[widget.selected]?.currentContext;
      if (chip == null || !chip.mounted) return;
      // The chips' own list only: the page itself never moves.
      final render = chip.findRenderObject();
      if (render == null) return;
      unawaited(
        Scrollable.of(chip).position.ensureVisible(
          render,
          alignment: 0.5,
          duration: BhcMotion.of(context).scroll,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l10n.discoverCategoryLabel,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
        child: Row(
          children: [
            for (final c in [null, ...widget.categories]) ...[
              KeyedSubtree(
                key: _keyOf(c?.id),
                child: ChoiceChip(
                  key: ValueKey('discover-category-${c?.id ?? 'all'}'),
                  label: Text(
                    c == null
                        ? l10n.discoverCategoryAll
                        : discoverCategoryName(c.name, l10n.localeName),
                  ),
                  selected: widget.selected == c?.id,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => widget.onSelected(c?.id),
                ),
              ),
              const SizedBox(width: BhcSpacing.sm),
            ],
          ],
        ),
      ),
    );
  }
}
