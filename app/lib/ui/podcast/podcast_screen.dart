import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/feed_refresh.dart';
import '../../domain/plain_text.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart'
    show PodcastNotSubscribedException, normalizeFeedUrl;
import '../../domain/screen_preferences.dart';
import 'episode_filter_bar.dart';
import 'episode_row.dart';
import 'episode_unfold.dart';
import '../shell/window_size.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/ivoox_own_feed.dart';
import '../../state/newer_feed.dart';
import '../library/folder_sheets.dart';
import '../discovery/person_widgets.dart';
import '../discovery/podroll_section.dart';
import 'podcast_header.dart';
import 'podcast_settings_screen.dart';
import '../../state/providers.dart';
import '../theme/bhc_tokens.dart';
import '../share/share_button.dart';
import '../widgets/empty_state.dart';
import '../widgets/episode_selection.dart';
import '../widgets/feed_error_message.dart';
import '../widgets/filled_search_field.dart';
import '../widgets/support_link.dart';
import '../widgets/bhc_app_bar.dart';

export '../widgets/format_duration.dart' show formatDuration;

enum _MenuAction { moveToFolder, markAllUnplayed, copyFeedAddress, unsubscribe }

/// A subscribed podcast and its episodes, in listening order.
///
/// [PodcastScreen.preview] is the same screen for a podcast that is not
/// followed yet: Follow instead of the settings, and only what needs no
/// stored podcast. When the podcast gets followed (here or elsewhere) the
/// screen turns into the normal one, in place.
class PodcastScreen extends ConsumerStatefulWidget {
  const PodcastScreen({super.key, required Podcast podcast})
    : _initial = podcast,
      _preview = false,
      followUrl = null,
      previewFeed = null,
      onFollowed = null;

  /// [podcast] is read from its feed and not stored; Follow subscribes to
  /// [followUrl] (the feed the podcast was read from).
  const PodcastScreen.preview({
    super.key,
    required Podcast podcast,
    required Uri this.followUrl,
    this.previewFeed,
    this.onFollowed,
  }) : _initial = podcast,
       _preview = true;

  /// The podcast as it was when the screen opened; the screen follows the
  /// stored one (a refresh changes its episodes) and falls back to this.
  final Podcast _initial;

  final bool _preview;
  final Uri? followUrl;
  final FeedUpdated? previewFeed;

  /// Preview: called with the podcast once it is followed, for an owner that
  /// takes over (the add flow). Without it the screen turns into the followed
  /// podcast in place.
  final ValueChanged<Podcast>? onFollowed;

  @override
  ConsumerState<PodcastScreen> createState() => _PodcastScreenState();
}

class _PodcastScreenState extends ConsumerState<PodcastScreen> {
  /// The remembered tab, order and Show archived (global, device only).
  ScreenPreferences get _prefs =>
      ref.read(screenPreferencesRepositoryProvider).current;

  final _search = TextEditingController();
  String _query = '';

  /// The order picked in a preview: kept here, as a podcast that is not
  /// followed has no stored settings.
  EpisodeSort? _previewSort;
  bool _followingNow = false;

  final _selection = EpisodeSelection();

  /// The episode unfolded inline (wide windows): one at a time.
  String? _unfolded;

  /// From this width of the screen a tap unfolds the row in place instead of
  /// opening the episode detail. The screen's own width, not the window's:
  /// a 1280 dp window with the sidebar and the Now Playing column leaves
  /// about 750 dp here, and the unfold (notes and bookmarks stacked below
  /// 640) still fits.
  static const double _unfoldMinWidth = 640;

  /// From this width of the screen, on a large window, rows are a table.
  static const double _tableMinWidth = 900;

  void _toggleUnfold(String guid) =>
      setState(() => _unfolded = _unfolded == guid ? null : guid);

  /// The scroll offset past which the cover header (cover and title) is out
  /// of view and the app bar takes over the title.
  static const _headerExtent = 200.0;
  final _scroll = ScrollController();
  bool _titleInBar = false;

  void _onScroll() {
    final past = _scroll.hasClients && _scroll.offset > _headerExtent;
    if (past != _titleInBar) setState(() => _titleInBar = past);
  }

  @override
  void initState() {
    super.initState();
    _selection.addListener(_onSelection);
    _scroll.addListener(_onScroll);
  }

  void _onSelection() => setState(() {});

  @override
  void dispose() {
    _selection
      ..removeListener(_onSelection)
      ..dispose();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _search.dispose();
    super.dispose();
  }

  /// Episodes swiped away and being archived: gone from the list at once,
  /// before the stored state says so (a dismissed row must leave the tree).
  /// A guid leaves the set as soon as the stored state shows it archived, or
  /// the archive failed.
  final _swiped = <String>{};

  /// Swipe: archives the episode and offers to undo it.
  Future<void> _archiveBySwipe(Podcast podcast, Episode episode) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final states = ref.read(episodeStateRepositoryProvider);
    setState(() => _swiped.add(episode.guid));
    try {
      await states.archive(podcast.feedUrl, episode.guid);
    } catch (_) {
      if (mounted) setState(() => _swiped.remove(episode.guid));
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.episodeArchived),
          action: SnackBarAction(
            label: l10n.episodeArchivedUndo,
            onPressed: () async {
              await states.unarchive(podcast.feedUrl, episode.guid);
              if (mounted) setState(() => _swiped.remove(episode.guid));
            },
          ),
        ),
      );
  }

  /// Pull-to-refresh: fetches this feed again; a failure shows its message.
  Future<void> _refresh(
    BuildContext context,
    WidgetRef ref,
    Podcast podcast,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(feedRefreshControllerProvider).refresh(podcast.feedUrl);
    } on FeedFetchException catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.feedErrorNetwork)));
    }
  }

  /// A swipe archives an episode of the normal list; the archived list has no
  /// swipe (Unarchive is in the episode menu).
  Widget _withSwipe(
    Podcast podcast,
    Episode episode,
    Widget tile, {
    required bool preview,
  }) {
    if (preview || _prefs.podcastShowArchived || _selection.active) return tile;
    return Dismissible(
      key: ValueKey('archive-${episode.guid}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: Theme.of(context).colorScheme.secondaryContainer,
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: const Icon(Icons.archive_outlined),
      ),
      onDismissed: (_) => unawaited(_archiveBySwipe(podcast, episode)),
      child: tile,
    );
  }

  Future<void> _openSettings(Podcast podcast) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PodcastSettingsScreen(podcast: podcast),
    ),
  );

  /// Unsubscribes after the listener confirms, then leaves the screen.
  Future<void> _unsubscribe(Podcast podcast) async {
    final navigator = Navigator.of(context);
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.unsubscribeConfirmTitle(podcast.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.unsubscribe),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(podcastRepositoryProvider).unsubscribe(podcast.feedUrl);
    navigator.pop();
  }

  /// Preview: follows the podcast; the stored one then replaces the preview.
  /// Returns the stored podcast, or null when following failed (the error is
  /// shown).
  Future<Podcast?> _follow() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    setState(() => _followingNow = true);
    Podcast? followed;
    try {
      final podcast = await ref
          .read(podcastRepositoryProvider)
          .subscribe(
            widget.followUrl ?? widget._initial.feedUrl,
            previewFeed: widget.previewFeed,
          );
      if (mounted) widget.onFollowed?.call(podcast);
      followed = podcast;
    } on FeedFetchException catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.feedErrorNetwork)));
    }
    if (mounted) setState(() => _followingNow = false);
    return followed;
  }

  var _followingOwnFeed = false;

  /// "Follow the current feed": subscribes to the show's own feed like any
  /// other follow and opens it. The iVoox subscription is kept. With
  /// [copyFrom] ("Switch to the new feed", D47), what the listener had on
  /// that podcast is copied to the new feed, which is kept too.
  Future<void> _followCurrentFeed(Uri feedUrl, {Podcast? copyFrom}) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    setState(() => _followingOwnFeed = true);
    try {
      final own = copyFrom == null
          ? await ref.read(podcastRepositoryProvider).subscribe(feedUrl)
          : await ref.read(feedSwitcherProvider).switchTo(copyFrom, feedUrl);
      if (!mounted) return;
      setState(() => _followingOwnFeed = false);
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => PodcastScreen(podcast: own)),
        ),
      );
    } on FeedFetchException catch (e) {
      if (!mounted) return;
      setState(() => _followingOwnFeed = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
    } catch (_) {
      if (!mounted) return;
      setState(() => _followingOwnFeed = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.selectionActionFailed)));
    }
  }

  /// Menu: every episode that is played or started goes back to unplayed
  /// (like the single-episode "mark unplayed": position cleared too), in one
  /// batch of synced writes. [changed] holds those episodes' states, which
  /// Undo restores. Not asked first: Undo is the way back, as for the
  /// selection's bulk marks.
  Future<void> _markAllUnplayed(
    Podcast podcast,
    Map<String, EpisodeState> changed,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final states = ref.read(episodeStateRepositoryProvider);
    try {
      await states.markUnplayedMany(podcast.feedUrl, changed.keys);
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.selectionActionFailed)));
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.podcastMarkedAllUnplayed(changed.length)),
          action: SnackBarAction(
            label: l10n.episodeArchivedUndo,
            onPressed: () => unawaited(() async {
              for (final e in changed.entries) {
                await states.restoreState(podcast.feedUrl, e.key, e.value);
              }
            }()),
          ),
        ),
      );
  }

  static EpisodeState _archivedCopy(EpisodeState s) => EpisodeState(
    position: s.position,
    played: s.played,
    playedAt: s.playedAt,
    archived: true,
  );

  /// What to show under the filters when no episode is listed: one muted
  /// line when a search matched nothing, else the empty state of the view.
  Widget _emptyView(AppLocalizations l10n, {required bool preview}) {
    if (preview) {
      return _query.trim().isNotEmpty
          ? NoMatchLine(
              l10n.podcastNoSearchResults,
              key: const ValueKey('podcast-empty'),
            )
          : EmptyState(
              key: const ValueKey('podcast-empty'),
              icon: Icons.podcasts,
              title: l10n.podcastEmptyAll,
            );
    }
    if (_prefs.podcastShowArchived) {
      return EmptyState(
        key: const ValueKey('podcast-empty'),
        icon: Icons.archive_outlined,
        title: l10n.podcastNoArchived,
      );
    }
    if (_query.trim().isNotEmpty) {
      return NoMatchLine(
        l10n.podcastNoSearchResults,
        key: const ValueKey('podcast-empty'),
      );
    }
    final (icon, title) = switch (_prefs.podcastFilter) {
      EpisodeFilter.unplayed => (Icons.done_all, l10n.podcastEmptyUnplayed),
      EpisodeFilter.inProgress => (
        Icons.play_circle_outline,
        l10n.podcastEmptyInProgress,
      ),
      EpisodeFilter.downloaded => (
        Icons.download_for_offline_outlined,
        l10n.podcastEmptyDownloaded,
      ),
      EpisodeFilter.all => (Icons.podcasts, l10n.podcastEmptyAll),
    };
    return EmptyState(
      key: const ValueKey('podcast-empty'),
      icon: icon,
      title: title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final initialKey = normalizeFeedUrl(widget._initial.feedUrl);
    // The snapshot the screen opened with stands in until the subscriptions
    // have loaded; after that the stored podcast is the truth, and a podcast
    // that is not in the loaded list was removed elsewhere.
    final subscriptions = ref.watch(subscriptionsProvider).value;
    Podcast? stored;
    for (final p in subscriptions ?? const <Podcast>[]) {
      if (normalizeFeedUrl(p.feedUrl) == initialKey) stored = p;
    }
    // A preview is not stored: it stays until the podcast is followed.
    final preview = widget._preview && stored == null;
    if (subscriptions != null && stored == null && !preview) {
      return Scaffold(
        appBar: BhcAppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l10n.podcastRemoved, textAlign: TextAlign.center),
          ),
        ),
      );
    }
    // A podcast that came from Home carries only the episodes Home shows
    // ([Podcast.partial]): never shown or acted on as the podcast. Until the
    // stored one has loaded there is only a loading state.
    if (stored == null && widget._initial.partial) {
      return Scaffold(
        appBar: BhcAppBar(),
        body: const Center(
          key: ValueKey('podcast-loading'),
          child: CircularProgressIndicator(),
        ),
      );
    }
    final podcast = stored ?? widget._initial;
    final ownFeed = ref
        .watch(ivooxOwnFeedProvider(normalizeFeedUrl(podcast.feedUrl)))
        .value;
    DateTime? storedNewest;
    for (final e in podcast.episodes) {
      final at = e.publishedAt;
      if (at != null && (storedNewest == null || at.isAfter(storedNewest))) {
        storedNewest = at;
      }
    }
    final newerFeed = stored == null
        ? null
        : ref
              .watch(
                newerFeedProvider((
                  feedUrl: normalizeFeedUrl(podcast.feedUrl),
                  title: podcast.title,
                  author: podcast.author,
                  newest: storedNewest,
                )),
              )
              .value;
    bool following(Uri feedUrl) => [
      for (final p in subscriptions ?? const <Podcast>[])
        normalizeFeedUrl(p.feedUrl),
    ].contains(normalizeFeedUrl(feedUrl));
    final problem = ref.watch(refreshProblemProvider(podcast.feedUrl)).value;
    final states =
        ref.watch(episodeStatesProvider(podcast.feedUrl)).value ?? const {};
    // The optimistic hidden set only bridges the gap until the stored state
    // shows the episode archived; from then on the stored state decides, so a
    // later unarchive (filter, player menu, sync) brings the episode back.
    _swiped.removeWhere((guid) => states[guid]?.archived ?? false);
    final onEpisodeTap = ref.watch(episodeTapProvider);
    final feed = normalizeFeedUrl(podcast.feedUrl);
    final downloads =
        ref.watch(podcastDownloadsProvider(podcast.feedUrl)).value ?? const {};
    final queued = {
      for (final entry in ref.watch(queueProvider).value ?? const [])
        if (normalizeFeedUrl(entry.podcast.feedUrl) == feed) entry.episode.guid,
    };

    // Swiped episodes count as archived at once, before the stored state.
    final effective = {
      for (final e in podcast.episodes)
        e.guid: _swiped.contains(e.guid)
            ? _archivedCopy(states[e.guid] ?? const EpisodeState())
            : states[e.guid] ?? const EpisodeState(),
    };
    // What "Mark all as unplayed" changes: the played and the started ones.
    final changedByUnplay = {
      for (final e in podcast.episodes)
        if (effective[e.guid]!.played ||
            effective[e.guid]!.position > Duration.zero)
          e.guid: effective[e.guid]!,
    };
    // Tab and Show archived are one global choice for every podcast (device
    // only). The order is the podcast's own (synced with its settings); until
    // one is picked it follows the synced default order, or the listening order
    // of a serial podcast (D45).
    final prefs =
        ref.watch(screenPreferencesProvider).value ??
        ref.read(screenPreferencesRepositoryProvider).current;
    final prefsRepo = ref.read(screenPreferencesRepositoryProvider);
    final ownSort = preview
        ? _previewSort
        : ref
              .watch(podcastPlaybackSettingsProvider(podcast.feedUrl))
              .value
              ?.episodeSort;
    final globalSort =
        ref.watch(playbackSettingsProvider).value?.defaultEpisodeSort ??
        EpisodeSort.newest;
    final ordered = sortEpisodesBy(
      podcast.episodes,
      podcast.type,
      episodeSortFor(podcast.type, own: ownSort, globalDefault: globalSort),
    );
    final defaultSort = defaultEpisodeSort(podcast.type, global: globalSort);
    // Show archived lists only the archived episodes; otherwise the tab
    // decides (archived episodes belong to no tab).
    final listed = searchEpisodes(
      preview
          ? ordered
          : prefs.podcastShowArchived
          ? ordered.where((e) => effective[e.guid]!.archived)
          : filterEpisodes(
              ordered,
              prefs.podcastFilter,
              states: effective,
              downloads: downloads,
            ),
      _query,
    );
    final shown = [
      for (final e in listed)
        if (_selection.contains(EpisodeRef(podcast.feedUrl, e.guid)))
          SelectionItem(
            podcast: podcast,
            episode: e,
            state: effective[e.guid]!,
            download: downloads[e.guid],
          ),
    ];
    final selecting = _selection.active;
    final totals = downloadedTotals(downloads.values);
    final description = podcast.description;
    // Loading more keeps episodes of the stored podcast.
    final capped = podcast.totalEpisodes != null && !preview;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (problem != null)
          _RefreshProblemNotice(problem: problem, feedUrl: podcast.feedUrl),
        if (ownFeed != null &&
            storedNewest != null &&
            ownFeed.newest.isAfter(storedNewest))
          _OldFeedNotice(
            lines: [
              l10n.ivooxStaleNotice(storedNewest.year),
              l10n.ivooxOwnFeedNotice,
            ],
            followLabel: l10n.ivooxFollowCurrentFeed,
            followed: following(ownFeed.feedUrl),
            busy: _followingOwnFeed,
            onFollow: () => unawaited(_followCurrentFeed(ownFeed.feedUrl)),
            onUnfollow: () => unawaited(_unsubscribe(podcast)),
          ),
        if (newerFeed != null && storedNewest != null)
          _OldFeedNotice(
            lines: [
              l10n.newerFeedNotice(storedNewest.year),
              l10n.newerFeedAvailable,
            ],
            followLabel: l10n.newerFeedSwitch,
            followed: following(newerFeed.feedUrl),
            busy: _followingOwnFeed,
            onFollow: () => unawaited(
              _followCurrentFeed(newerFeed.feedUrl, copyFrom: podcast),
            ),
            onUnfollow: () => unawaited(_unsubscribe(podcast)),
          ),
        if (podcast.totalEpisodes case final total?)
          _EpisodeCapNotice(
            total: total,
            shown: podcast.episodeCap ?? podcast.episodes.length,
          ),
        PodcastHeader(
          podcast: podcast,
          episodes: podcast.episodes.length,
          downloaded: totals.count,
          downloadedBytes: totals.bytes,
          onSettings: preview ? null : () => unawaited(_openSettings(podcast)),
          onFollow: preview ? () => unawaited(_follow()) : null,
          following: _followingNow,
        ),
        if (description != null) PodcastAbout(description: description),
        if (podcast.fundingUrl != null) SupportLink(podcast: podcast),
        PodcastPeopleSection(podcast: podcast),
        PodrollSection(podcast: podcast),
        EpisodeFilterBar(
          filter: prefs.podcastFilter,
          unplayed: unplayedCount(podcast.episodes, effective),
          showArchived: prefs.podcastShowArchived,
          sort: ownSort ?? defaultSort,
          ownSort: ownSort,
          defaultSort: defaultSort,
          onFilter: (f) => unawaited(prefsRepo.setPodcastFilter(f)),
          onShowArchived: (on) =>
              unawaited(prefsRepo.setPodcastShowArchived(on)),
          showFilters: !preview,
          onSort: (s) => preview
              ? setState(() => _previewSort = s)
              : unawaited(
                  ref
                      .read(podcastPlaybackSettingsRepositoryProvider)
                      .setEpisodeSort(podcast.feedUrl, s),
                ),
        ),
        _SearchField(
          controller: _search,
          onChanged: (q) => setState(() => _query = q),
        ),
        if (listed.isEmpty) _emptyView(l10n, preview: preview),
      ],
    );
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selection.exit();
      },
      child: Scaffold(
        appBar: selecting
            ? SelectionAppBar(
                count: shown.length,
                onCancel: _selection.exit,
                onSelectAll: () => _selection.selectAll([
                  for (final e in listed) EpisodeRef(podcast.feedUrl, e.guid),
                ]),
              )
            : BhcAppBar(
                title: _titleInBar
                    ? Text(decodeHtmlEntities(podcast.title))
                    : null,
                actions: preview
                    ? [SharePodcastButton(podcast: podcast)]
                    : [
                        SharePodcastButton(podcast: podcast),
                        IconButton(
                          tooltip: l10n.episodeSelect,
                          icon: const Icon(Icons.checklist),
                          onPressed: _selection.start,
                        ),
                        PopupMenuButton<_MenuAction>(
                          tooltip: l10n.moreOptions,
                          onSelected: (action) async {
                            switch (action) {
                              case _MenuAction.moveToFolder:
                                await showMoveToFolderSheet(
                                  context,
                                  ref,
                                  podcast,
                                );
                              case _MenuAction.markAllUnplayed:
                                await _markAllUnplayed(
                                  podcast,
                                  changedByUnplay,
                                );
                              case _MenuAction.copyFeedAddress:
                                // Never the credentials of a private feed.
                                await Clipboard.setData(
                                  ClipboardData(
                                    text: podcast.feedUrl
                                        .replace(userInfo: '')
                                        .toString(),
                                  ),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      l10n.podcastFeedAddressCopied,
                                    ),
                                  ),
                                );
                              case _MenuAction.unsubscribe:
                                await _unsubscribe(podcast);
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: _MenuAction.moveToFolder,
                              child: Text(l10n.folderMoveTo),
                            ),
                            PopupMenuItem(
                              value: _MenuAction.markAllUnplayed,
                              enabled: changedByUnplay.isNotEmpty,
                              child: Text(l10n.podcastMarkAllUnplayed),
                            ),
                            PopupMenuItem(
                              value: _MenuAction.copyFeedAddress,
                              child: Text(l10n.podcastCopyFeedAddress),
                            ),
                            PopupMenuItem(
                              value: _MenuAction.unsubscribe,
                              child: Text(l10n.unsubscribe),
                            ),
                          ],
                        ),
                      ],
              ),
        bottomNavigationBar: selecting
            ? SelectionActionBar(items: shown, onDone: _selection.exit)
            : null,
        body: LayoutBuilder(
          builder: (context, box) {
            final unfold = box.maxWidth >= _unfoldMinWidth;
            final table =
                unfold &&
                box.maxWidth >= _tableMinWidth &&
                WindowSizeClass.of(MediaQuery.sizeOf(context).width) ==
                    WindowSizeClass.large;
            final list = ListView.builder(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: listed.length + (capped ? 2 : 1),
              itemBuilder: (context, index) {
                if (capped && index == listed.length + 1) {
                  return _LoadMoreEpisodes(feedUrl: podcast.feedUrl);
                }
                if (index == 0) {
                  return table && listed.isNotEmpty
                      ? Column(children: [header, const EpisodeTableHeader()])
                      : header;
                }
                final episode = listed[index - 1];
                EpisodeRef refOf(Episode e) =>
                    EpisodeRef(podcast.feedUrl, e.guid);
                final open = unfold && !selecting && _unfolded == episode.guid;
                return _withSwipe(
                  podcast,
                  episode,
                  Column(
                    children: [
                      EpisodeRow(
                        key: ValueKey(episode.guid),
                        podcast: podcast,
                        episode: episode,
                        state: effective[episode.guid]!,
                        queued: queued.contains(episode.guid),
                        download: downloads[episode.guid],
                        onPlay: () => onEpisodeTap(podcast, episode),
                        onOpen: unfold
                            ? () => _toggleUnfold(episode.guid)
                            : null,
                        expanded: open,
                        table: table,
                        selected: selecting
                            ? _selection.contains(refOf(episode))
                            : null,
                        followed: !preview,
                        followForDownload: _follow,
                        onSelect: preview
                            ? null
                            : () => _selection.start(refOf(episode)),
                        onToggle: () => _selection.toggle(refOf(episode)),
                      ),
                      if (open)
                        EpisodeUnfold(podcast: podcast, episode: episode),
                    ],
                  ),
                  preview: preview,
                );
              },
            );
            // A preview has nothing stored to refresh.
            return preview
                ? list
                : RefreshIndicator(
                    onRefresh: () => _refresh(context, ref, podcast),
                    child: list,
                  );
          },
        ),
      ),
    );
  }
}

/// The local episode search: filters the list by title as the user types.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.md,
      ),
      child: FilledSearchField(
        fieldKey: const ValueKey('episode-search'),
        controller: controller,
        hint: l10n.podcastSearchHint,
        clearTooltip: l10n.podcastSearchClear,
        onChanged: onChanged,
      ),
    );
  }
}

/// The end of the list of a capped podcast: keeps [episodeCapStep] more of the
/// newest episodes and reads the feed again (D43). Shown only while the feed
/// has episodes that are not kept.
class _LoadMoreEpisodes extends ConsumerStatefulWidget {
  const _LoadMoreEpisodes({required this.feedUrl});

  final Uri feedUrl;

  @override
  ConsumerState<_LoadMoreEpisodes> createState() => _LoadMoreEpisodesState();
}

class _LoadMoreEpisodesState extends ConsumerState<_LoadMoreEpisodes> {
  bool _loading = false;

  Future<void> _load() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    setState(() => _loading = true);
    try {
      await ref
          .read(podcastRepositoryProvider)
          .loadMoreEpisodes(widget.feedUrl);
    } on FeedFetchException catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.feedErrorNetwork)));
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: _loading
            ? const CircularProgressIndicator()
            : OutlinedButton(
                onPressed: _load,
                child: Text(l10n.episodeCapLoadMore(episodeCapStep)),
              ),
      ),
    );
  }
}

/// Says that the followed feed stopped updating while the show has a current
/// feed (iVoox D44, any feed D47) and offers to follow it with
/// [followLabel]; once followed, to stop following the old one.
class _OldFeedNotice extends StatelessWidget {
  const _OldFeedNotice({
    required this.lines,
    required this.followLabel,
    required this.followed,
    required this.busy,
    required this.onFollow,
    required this.onUnfollow,
  });

  final List<String> lines;
  final String followLabel;
  final bool followed;
  final bool busy;
  final VoidCallback onFollow;
  final VoidCallback onUnfollow;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in lines)
                      Text(
                        line,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: busy ? null : (followed ? onUnfollow : onFollow),
              child: Text(followed ? l10n.ivooxUnfollowOldFeed : followLabel),
            ),
          ),
        ],
      ),
    );
  }
}

/// Says that only the newest episodes of a very large feed are kept (D43).
class _EpisodeCapNotice extends StatelessWidget {
  const _EpisodeCapNotice({required this.total, required this.shown});

  final int total;
  final int shown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              AppLocalizations.of(context).episodeCapNotice(total, shown),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// Why the last refresh failed. For a private feed that refuses the stored
/// login, or whose saved login cannot be read, it offers to sign in again.
class _RefreshProblemNotice extends ConsumerWidget {
  const _RefreshProblemNotice({required this.problem, required this.feedUrl});

  final RefreshProblem problem;
  final Uri feedUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final signInOffered =
        problem == RefreshProblem.unauthorized ||
        problem == RefreshProblem.loginUnreadable;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (problem) {
            RefreshProblem.unauthorized => l10n.refreshUnauthorizedNotice,
            RefreshProblem.loginUnreadable => l10n.refreshLoginUnreadableNotice,
            RefreshProblem.failed => l10n.refreshFailedNotice,
          }, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (signInOffered)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => _SignInDialog(feedUrl: feedUrl),
                ),
                child: Text(l10n.refreshSignIn),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for the username and password again and refreshes with them. Closes
/// when the refresh works; shows the error and stays open when it does not.
class _SignInDialog extends ConsumerStatefulWidget {
  const _SignInDialog({required this.feedUrl});

  final Uri feedUrl;

  @override
  ConsumerState<_SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends ConsumerState<_SignInDialog> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  FeedFetchErrorKind? _error;
  bool _removed = false;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _removed = false;
    });
    FeedFetchErrorKind? error;
    var removed = false;
    try {
      await ref
          .read(feedRefreshControllerProvider)
          .refresh(
            widget.feedUrl,
            credentials: FeedCredentials(
              username: _username.text,
              password: _password.text,
            ),
          );
    } on FeedFetchException catch (e) {
      error = e.kind;
    } on PodcastNotSubscribedException {
      removed = true;
    } catch (_) {
      error = FeedFetchErrorKind.network;
    }
    if (!mounted) return;
    if (error == null && !removed) {
      navigator.pop();
    } else {
      setState(() {
        _busy = false;
        _error = error;
        _removed = removed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    return AlertDialog(
      title: Text(l10n.refreshSignInTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _username,
            enabled: !_busy,
            autocorrect: false,
            autofillHints: const [AutofillHints.username],
            decoration: InputDecoration(labelText: l10n.usernameLabel),
          ),
          TextField(
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(labelText: l10n.passwordLabel),
          ),
          if (error != null || _removed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error == null
                    ? l10n.podcastRemoved
                    : feedErrorMessage(l10n, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.dialogCancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l10n.refreshSignIn),
        ),
      ],
    );
  }
}
