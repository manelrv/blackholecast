import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/network_status.dart';
import '../../domain/podcast.dart';
import '../../domain/radio_station.dart';
import '../../domain/search_repository.dart';
import '../../domain/search_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../search/search_action_ui.dart';
import '../search/search_actions.dart';
import '../search/search_filter.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../radio/radio_library.dart' show radioErrorMessage;
import '../radio/station_row.dart';
import '../search/search_groups_view.dart'
    show SearchGroup, searchDirectoryMessage;
import '../search/search_rows.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/group_label.dart';

/// Widest the search panel gets.
const double searchPanelMaxWidth = 640;

/// Share of the window's height the panel may take.
const double searchPanelMaxHeightShare = 0.7;

/// Rows per group under All.
const int searchPanelGroupLimit = 4;

/// Rows per group under a filter (the panel stays compact: the rest is in
/// "See all results").
const int searchPanelFilteredLimit = 8;

/// One selectable row of the panel, in the order the keyboard walks them.
sealed class PanelItem {
  const PanelItem();

  /// Identifies the row across rebuilds (feed URL, guid, bookmark id, action
  /// id), so the keyboard highlight can follow it when rows come or go before
  /// it (the directory's reply arrives after the local rows).
  String get id;
}

class PanelLink extends PanelItem {
  const PanelLink(this.uri);
  final Uri uri;

  @override
  String get id => 'link:$uri';
}

/// An app action or place (T3, S6); the group comes first.
class PanelAction extends PanelItem {
  const PanelAction(this.action);
  final SearchAction action;

  @override
  String get id => 'action:${action.kind.name}:${action.targetId ?? ''}';
}

class PanelPodcast extends PanelItem {
  const PanelPodcast(this.podcast);
  final Podcast podcast;

  @override
  String get id => 'podcast:${podcast.feedUrl}';
}

class PanelEpisode extends PanelItem {
  const PanelEpisode(this.hit);
  final EpisodeHit hit;

  @override
  String get id => 'episode:${hit.podcast.feedUrl}|${hit.episode.guid}';
}

class PanelTranscript extends PanelItem {
  const PanelTranscript(this.hit);
  final TranscriptHit hit;

  @override
  String get id => 'transcript:${hit.podcast.feedUrl}|${hit.episode.guid}';
}

class PanelBookmark extends PanelItem {
  const PanelBookmark(this.hit);
  final BookmarkHit hit;

  @override
  String get id => 'bookmark:${hit.bookmark.id}';
}

class PanelDiscover extends PanelItem {
  const PanelDiscover(this.result);
  final SearchResult result;

  @override
  String get id => 'discover:${result.feedUrl}';
}

/// The last row: opens the Search destination with the query.
class PanelSeeAll extends PanelItem {
  const PanelSeeAll();

  @override
  String get id => 'see-all';
}

SearchGroup? _groupOf(PanelItem item) => switch (item) {
  PanelAction() => SearchGroup.actions,
  PanelPodcast() => SearchGroup.podcasts,
  PanelEpisode() => SearchGroup.episodes,
  PanelTranscript() => SearchGroup.transcripts,
  PanelBookmark() => SearchGroup.bookmarks,
  PanelDiscover() => SearchGroup.discover,
  _ => null,
};

/// The rows of the panel for [results] under [filter]: the link row alone for
/// a link, else the actions (under All only, at most [maxSearchActions]),
/// each shown group cut to its limit, then "See all results". Empty while
/// nothing was answered yet.
List<PanelItem> panelItems(
  SearchResults? results,
  SearchFilter filter, [
  List<SearchAction> actions = const [],
]) {
  if (results == null) return const [];
  final link = results.link;
  if (link != null) return [PanelLink(link)];
  final limit = filter == SearchFilter.all
      ? searchPanelGroupLimit
      : searchPanelFilteredLimit;
  return [
    if (filter.showsActions)
      for (final a in actions.take(maxSearchActions)) PanelAction(a),
    if (filter.showsPodcasts)
      for (final p in results.podcasts.items.take(limit)) PanelPodcast(p),
    if (filter.showsDiscover)
      for (final d in dedupeByFeed(results.discover.items).take(limit))
        PanelDiscover(d),
    if (filter.showsBookmarks)
      for (final b in results.bookmarks.items.take(limit)) PanelBookmark(b),
    if (filter.showsEpisodes)
      for (final e in results.episodes.items.take(limit)) PanelEpisode(e),
    if (filter.showsTranscripts)
      for (final t in results.transcripts.items.take(limit)) PanelTranscript(t),
    const PanelSeeAll(),
  ];
}

/// The desktop search panel (T2, S4): the filters, then the grouped results
/// as compact rows, then "See all results". Sits in an overlay under the top
/// bar's field; the bar owns the keyboard and passes the [highlight] (an
/// index into [items]; -1 for none).
class SearchPanel extends ConsumerWidget {
  const SearchPanel({
    super.key,
    required this.results,
    required this.items,
    required this.highlight,
    required this.query,
    required this.onActivate,
    required this.onRetry,
  });

  final SearchResults? results;
  final List<PanelItem> items;
  final int highlight;
  final String query;
  final ValueChanged<PanelItem> onActivate;
  final VoidCallback onRetry;

  Widget _status(BuildContext context, String text, {Key? key, Widget? lead}) {
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: BhcColors.of(context).muted);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.md,
        vertical: BhcSpacing.sm,
      ),
      child: Row(
        children: [
          if (lead != null) ...[lead, const SizedBox(width: BhcSpacing.md)],
          Expanded(
            child: Text(text, key: key, style: muted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final filter = ref.watch(searchFilterProvider);
    final offline = ref.watch(networkTypeProvider).value == NetworkType.none;
    final now = ref.read(homeClockProvider)();
    final r = results;
    // Stations (live radio, S4.1): not keyboard rows (the bar's keyboard walks
    // [items]); a click or tap plays one.
    final radio = r == null || r.link != null || !filter.showsRadio
        ? null
        : ref.watch(radioSearchProvider(r.query));
    final stations = (radio?.value ?? const <RadioStation>[]).take(
      filter == SearchFilter.all
          ? searchPanelGroupLimit
          : searchPanelFilteredLimit,
    );
    final titles = {
      SearchGroup.actions: l10n.searchGroupActions,
      SearchGroup.podcasts: l10n.searchGroupPodcasts,
      SearchGroup.episodes: l10n.searchGroupEpisodes,
      SearchGroup.transcripts: l10n.searchGroupTranscripts,
      SearchGroup.bookmarks: l10n.searchGroupBookmarks,
      SearchGroup.discover: l10n.searchGroupDiscover,
      SearchGroup.radio: l10n.searchGroupRadio,
    };
    final rows = <Widget>[];
    SearchGroup? current;
    Widget? seeAll;

    // The directory's own line (loading, failed): the Discover new slot,
    // right after the podcasts.
    final discoverPending =
        r != null &&
        r.link == null &&
        filter.showsDiscover &&
        r.discover.items.isEmpty &&
        (r.directory == DirectoryStatus.loading ||
            r.directory == DirectoryStatus.failed);
    final discoverStatus = <Widget>[
      if (discoverPending) ...[
        GroupLabel(
          l10n.searchGroupDiscover,
          key: const ValueKey('panel-group-discover'),
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.md,
            BhcSpacing.md,
            BhcSpacing.md,
            BhcSpacing.xs,
          ),
        ),
        if (r.directory == DirectoryStatus.failed)
          Row(
            children: [
              Expanded(
                child: _status(
                  context,
                  searchDirectoryMessage(
                    l10n,
                    r.directoryError,
                    offline: offline,
                  ),
                  key: const ValueKey('panel-discover-error'),
                ),
              ),
              if (r.directoryError != SearchErrorKind.invalidQuery)
                TextButton(
                  key: const ValueKey('panel-discover-retry'),
                  onPressed: onRetry,
                  child: Text(l10n.searchRetry),
                ),
            ],
          )
        else
          _status(
            context,
            l10n.searchDirectoryLoading,
            key: const ValueKey('panel-discover-loading'),
            lead: const SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    ];
    var statusShown = false;

    for (final (i, item) in items.indexed) {
      final group = _groupOf(item);
      if (!statusShown &&
          (group == SearchGroup.bookmarks ||
              group == SearchGroup.episodes ||
              group == SearchGroup.transcripts ||
              item is PanelSeeAll)) {
        statusShown = true;
        rows.addAll(discoverStatus);
      }
      if (group != null && group != current) {
        current = group;
        rows.add(
          GroupLabel(
            titles[group]!,
            key: ValueKey('panel-group-${group.name}'),
            padding: const EdgeInsets.fromLTRB(
              BhcSpacing.md,
              BhcSpacing.md,
              BhcSpacing.md,
              BhcSpacing.xs,
            ),
          ),
        );
      }
      final selected = i == highlight;
      final row = switch (item) {
        PanelLink(:final uri) => SearchHitRow(
          key: const ValueKey('panel-link'),
          leading: const SizedBox.square(
            dimension: 40,
            child: Icon(Icons.link),
          ),
          title: l10n.searchAddFeedTitle,
          subtitle: uri.toString(),
          compact: true,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelAction(:final action) => SearchActionRow(
          key: ValueKey('panel-row-$i'),
          action: action,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelPodcast(:final podcast) => PodcastHitRow(
          key: ValueKey('panel-row-$i'),
          podcast: podcast,
          compact: true,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelEpisode(:final hit) => EpisodeHitRow(
          key: ValueKey('panel-row-$i'),
          hit: hit,
          now: now,
          compact: true,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelTranscript(:final hit) => TranscriptHitRow(
          key: ValueKey('panel-row-$i'),
          hit: hit,
          compact: true,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelBookmark(:final hit) => BookmarkHitRow(
          key: ValueKey('panel-row-$i'),
          hit: hit,
          compact: true,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelDiscover(:final result) => DiscoverHitRow(
          key: ValueKey('panel-row-$i'),
          result: result,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
        PanelSeeAll() => SearchHitRow(
          key: const ValueKey('panel-see-all'),
          leading: const SizedBox.square(
            dimension: 40,
            child: Icon(Icons.search),
          ),
          title: l10n.searchSeeAllResults,
          compact: true,
          highlighted: selected,
          onTap: () => onActivate(item),
        ),
      };
      if (item is PanelSeeAll) {
        seeAll = row;
      } else {
        rows.add(row);
      }
    }
    final tail = <Widget>[
      if (stations.isNotEmpty) ...[
        GroupLabel(
          l10n.searchGroupRadio,
          key: const ValueKey('panel-group-radio'),
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.md,
            BhcSpacing.md,
            BhcSpacing.md,
            BhcSpacing.xs,
          ),
        ),
        for (final station in stations)
          StationRow(
            key: ValueKey('panel-station-${station.id}'),
            station: station,
            compact: true,
          ),
      ] else if (filter == SearchFilter.radio && (radio?.hasError ?? false))
        Row(
          children: [
            Expanded(
              child: _status(
                context,
                radioErrorMessage(l10n, offline: offline),
                key: const ValueKey('panel-radio-error'),
              ),
            ),
            TextButton(
              key: const ValueKey('panel-radio-retry'),
              onPressed: () => ref.invalidate(radioSearchProvider(r!.query)),
              child: Text(l10n.searchRetry),
            ),
          ],
        ),
    ];
    final hasHits = items.any((i) => i is! PanelSeeAll);
    if (r != null &&
        !hasHits &&
        !discoverPending &&
        stations.isEmpty &&
        !(radio?.isLoading ?? false) &&
        !(filter == SearchFilter.radio && (radio?.hasError ?? false))) {
      tail.add(
        _status(
          context,
          l10n.searchNoResultsFor(query),
          key: const ValueKey('panel-no-results'),
        ),
      );
    }
    final scroll = [...rows, ...tail, ?seeAll];
    final theme = Theme.of(context);
    return Material(
      key: const ValueKey('search-panel'),
      elevation: 8,
      color: theme.colorScheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: BhcShapes.of(context).border(
        BhcShapes.of(context).card,
        side: BorderSide(
          color: BhcColors.of(context).hairline,
          width: BhcStroke.hairline,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: BhcSpacing.sm),
            child: SearchFilterChips(
              padding: EdgeInsets.symmetric(horizontal: BhcSpacing.md),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: BhcSpacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: scroll,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
