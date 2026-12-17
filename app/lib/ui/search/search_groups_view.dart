import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/podcast.dart';
import '../../domain/radio_station.dart';
import '../../domain/search_repository.dart';
import '../../domain/search_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../radio/station_row.dart';
import '../widgets/group_label.dart';
import 'search_action_ui.dart';
import 'search_actions.dart';
import 'search_filter.dart';
import 'search_rows.dart';

/// The groups of unified search results, in order.
enum SearchGroup {
  actions,
  podcasts,
  discover,
  bookmarks,
  episodes,
  transcripts,
  radio,
}

/// The line for a directory that did not answer: [kind] says why (the text
/// was invalid, or the network failed, which reads "offline" when the device
/// has no connection).
String searchDirectoryMessage(
  AppLocalizations l10n,
  SearchErrorKind? kind, {
  required bool offline,
}) => kind == SearchErrorKind.invalidQuery
    ? l10n.searchErrorInvalid
    : offline
    ? l10n.searchOffline
    : l10n.searchErrorNetwork;

/// How many results of a group the Search screen shows before "See all N".
const searchScreenGroupLimit = 5;

/// The grouped results of the Search screen (not scrolling: it sits in the
/// screen's list): per group a label, its rows and, when the group has more
/// than [searchScreenGroupLimit], a "See all N" that expands it in place
/// ([expanded], [onExpand]). A filter other than [SearchFilter.all] shows
/// only its groups, in full.
///
/// Radio stations ([radio], from `radioSearchProvider`, asked by the screen)
/// are the last group; their loading and failure are the screen's, so the group
/// only shows stations.
///
/// Under [SearchFilter.all] and [SearchFilter.podcasts] the podcast results
/// are two adjacent groups, Following (yours) then Discover new (the
/// directory), followed by the bookmarks, episodes and transcripts. The
/// directory also shows its own status after the local groups: a small
/// loading line while the directory answers, the failure line when it did
/// not ([directoryMessage], with Retry through [onRetry]).
class SearchGroupsView extends StatelessWidget {
  const SearchGroupsView({
    super.key,
    required this.results,
    required this.filter,
    required this.expanded,
    required this.onExpand,
    required this.onRetry,
    required this.directoryMessage,
    required this.onPodcast,
    required this.onEpisode,
    required this.onTranscript,
    required this.onBookmark,
    required this.discoverRow,
    required this.now,
    required this.bookmarkPlayable,
    this.actions = const [],
    this.onAction,
    this.radio = const [],
  });

  final SearchResults results;
  final SearchFilter filter;
  final Set<SearchGroup> expanded;
  final ValueChanged<SearchGroup> onExpand;
  final VoidCallback onRetry;

  /// The line for a failed directory (offline, error, invalid text).
  final String Function(SearchErrorKind? kind) directoryMessage;
  final ValueChanged<Podcast> onPodcast;
  final ValueChanged<EpisodeHit> onEpisode;
  final ValueChanged<TranscriptHit> onTranscript;
  final ValueChanged<BookmarkHit> onBookmark;
  final Widget Function(SearchResult result) discoverRow;
  final DateTime now;

  /// Whether the bookmark's episode is stored here (else its row is inert).
  final bool Function(Bookmark bookmark) bookmarkPlayable;

  /// The Actions group (T3, S6), shown first under [SearchFilter.all] as a
  /// compact list; [onAction] runs one.
  final List<SearchAction> actions;
  final ValueChanged<SearchAction>? onAction;

  /// The stations that match, under [SearchFilter.showsRadio].
  final List<RadioStation> radio;

  /// Whether [results] has any row to show under [filter] (the screen shows
  /// its loading, failure or empty state otherwise).
  static bool hasRows(
    SearchResults results,
    SearchFilter filter, [
    List<SearchAction> actions = const [],
    List<RadioStation> radio = const [],
  ]) =>
      (filter.showsActions && actions.isNotEmpty) ||
      (filter.showsRadio && radio.isNotEmpty) ||
      (filter.showsPodcasts && results.podcasts.items.isNotEmpty) ||
      (filter.showsEpisodes && results.episodes.items.isNotEmpty) ||
      (filter.showsTranscripts && results.transcripts.items.isNotEmpty) ||
      (filter.showsBookmarks && results.bookmarks.items.isNotEmpty) ||
      (filter.showsDiscover && results.discover.items.isNotEmpty);

  static SearchHits<SearchResult> _deduped(SearchHits<SearchResult> hits) {
    final items = dedupeByFeed(hits.items);
    return SearchHits(items, items.length);
  }

  bool _limited(SearchGroup group) =>
      filter == SearchFilter.all && !expanded.contains(group);

  /// The rows of [hits] under the limit, and the "See all" under them.
  List<Widget> _group<T>(
    BuildContext context,
    SearchGroup group,
    String title,
    SearchHits<T> hits,
    Widget Function(T item) row,
  ) {
    if (hits.items.isEmpty) return const [];
    final l10n = AppLocalizations.of(context);
    final limited = _limited(group);
    final shown = limited
        ? hits.items.take(searchScreenGroupLimit).toList()
        : hits.items;
    final more = limited && hits.total > shown.length;
    return [
      GroupLabel(title, key: ValueKey('search-group-${group.name}')),
      for (final item in shown) row(item),
      if (more)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: BhcSpacing.sm),
            child: TextButton(
              key: ValueKey('search-see-all-${group.name}'),
              onPressed: () => onExpand(group),
              child: Text(l10n.searchSeeAll(hits.total)),
            ),
          ),
        ),
    ];
  }

  Widget _discoverStatus(BuildContext context, AppLocalizations l10n) {
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: BhcColors.of(context).muted);
    final failed = results.directory == DirectoryStatus.failed;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.sm,
      ),
      child: Row(
        children: [
          if (!failed) ...[
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: BhcSpacing.md),
          ],
          Expanded(
            child: Text(
              failed
                  ? directoryMessage(results.directoryError)
                  : l10n.searchDirectoryLoading,
              key: ValueKey(
                failed ? 'search-discover-error' : 'search-discover-loading',
              ),
              style: muted,
            ),
          ),
          if (failed && results.directoryError != SearchErrorKind.invalidQuery)
            TextButton(
              key: const ValueKey('search-discover-retry'),
              onPressed: onRetry,
              child: Text(l10n.searchRetry),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final discover =
        filter.showsDiscover &&
        results.discover.items.isEmpty &&
        (results.directory == DirectoryStatus.loading ||
            results.directory == DirectoryStatus.failed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (filter.showsActions && actions.isNotEmpty) ...[
          GroupLabel(
            l10n.searchGroupActions,
            key: const ValueKey('search-group-actions'),
          ),
          for (final action in actions)
            SearchActionRow(
              key: searchActionKey(action),
              action: action,
              onTap: () => onAction?.call(action),
            ),
        ],
        if (filter.showsPodcasts)
          ..._group<Podcast>(
            context,
            SearchGroup.podcasts,
            l10n.searchGroupPodcasts,
            results.podcasts,
            (p) => PodcastHitRow(
              key: ValueKey('search-podcast-${p.feedUrl}'),
              podcast: p,
              onTap: () => onPodcast(p),
            ),
          ),
        if (filter.showsDiscover)
          ..._group<SearchResult>(
            context,
            SearchGroup.discover,
            l10n.searchGroupDiscover,
            _deduped(results.discover),
            discoverRow,
          ),
        if (discover) ...[
          if (results.discover.items.isEmpty)
            GroupLabel(
              l10n.searchGroupDiscover,
              key: const ValueKey('search-group-discover'),
            ),
          _discoverStatus(context, l10n),
        ],
        if (filter.showsBookmarks)
          ..._group<BookmarkHit>(
            context,
            SearchGroup.bookmarks,
            l10n.searchGroupBookmarks,
            results.bookmarks,
            (h) => BookmarkHitRow(
              key: ValueKey('search-bookmark-${h.bookmark.id}'),
              hit: h,
              onTap: bookmarkPlayable(h.bookmark) ? () => onBookmark(h) : null,
            ),
          ),
        if (filter.showsEpisodes)
          ..._group<EpisodeHit>(
            context,
            SearchGroup.episodes,
            l10n.searchGroupEpisodes,
            results.episodes,
            (h) => EpisodeHitRow(
              key: ValueKey(
                'search-episode-${h.podcast.feedUrl}-${h.episode.guid}',
              ),
              hit: h,
              now: now,
              onTap: () => onEpisode(h),
            ),
          ),
        if (filter.showsTranscripts)
          ..._group<TranscriptHit>(
            context,
            SearchGroup.transcripts,
            l10n.searchGroupTranscripts,
            results.transcripts,
            (h) => TranscriptHitRow(
              key: ValueKey(
                'search-transcript-${h.podcast.feedUrl}-${h.episode.guid}',
              ),
              hit: h,
              onTap: () => onTranscript(h),
            ),
          ),
        if (filter.showsRadio)
          ..._group<RadioStation>(
            context,
            SearchGroup.radio,
            l10n.searchGroupRadio,
            SearchHits(radio, radio.length),
            (s) =>
                StationRow(key: ValueKey('search-station-${s.id}'), station: s),
          ),
      ],
    );
  }
}
