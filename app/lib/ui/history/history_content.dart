import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/library_view.dart' show foldForSearch;
import '../../domain/listening_history.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../episode/episode_detail_screen.dart';
import '../episode/episode_actions_menu.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/empty_state.dart';
import '../widgets/filled_search_field.dart';

/// The content of the listening history (S2, S3, S8): every episode listened
/// to, across all podcasts, last listen first and grouped by day. Tap opens
/// the episode detail (from the snapshot when the episode is no longer
/// stored), a search box and a podcast filter narrow the list, a swipe or the
/// long-press menu removes one entry (with Undo), and "Clear history" in the ⋯
/// menu removes them all behind a confirmation. The podcast filter sits behind
/// the filter icon and is remembered on the device. Removing never touches the
/// listening progress or downloads.
///
/// A sliver, so the History screen and the Library's Historial section (I25)
/// show the same thing. With a [header] (the screen) it is built first and
/// gets the filter and ⋯ buttons for its title row; without one (the Library)
/// they sit at the end of the search row, and nothing is above the list.
class HistoryContent extends ConsumerStatefulWidget {
  const HistoryContent({super.key, required this.clock, this.header});

  /// The current time, for the Today and Yesterday headers.
  final DateTime Function() clock;

  /// The title row, given the filter and ⋯ buttons (none while the history
  /// is empty).
  final Widget Function(BuildContext context, List<Widget> actions)? header;

  @override
  ConsumerState<HistoryContent> createState() => _HistoryContentState();
}

class _HistoryContentState extends ConsumerState<HistoryContent> {
  final _search = TextEditingController();
  var _query = '';

  /// The normalized feed URL of the podcast filter (remembered on the device,
  /// one for the screen); null shows every podcast. A stored podcast that has
  /// no entry any more filters nothing.
  String? get _feed =>
      ref.read(screenPreferencesRepositoryProvider).current.historyFeed;

  /// Rows swiped away or removed from the menu: they leave the tree in the
  /// same frame. The repository is only told when the Undo snackbar is gone
  /// (or the screen closes), so Undo is a plain "keep it".
  final _dismissed = <String>{};
  final _pending = <String, HistoryEntry>{};

  late final HistoryRepository _history;
  ScaffoldMessengerState? _messenger;

  static String _id(HistoryEntry e) =>
      '${normalizeFeedUrl(e.feedUrl)}|${e.guid}';

  @override
  void initState() {
    super.initState();
    _history = ref.read(historyRepositoryProvider);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    final messenger = _messenger;
    if (_pending.isNotEmpty) {
      // Leaving finishes the removals; their Undo has nothing left to undo.
      for (final e in _pending.values.toList()) {
        unawaited(_commit(e));
      }
      if (messenger != null) {
        scheduleMicrotask(() {
          if (messenger.mounted) messenger.hideCurrentSnackBar();
        });
      }
    }
    _search.dispose();
    super.dispose();
  }

  /// Hides [e] and offers Undo; the removal is final when the snackbar goes.
  void _remove(HistoryEntry e) {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final id = _id(e);
    setState(() {
      _dismissed.add(id);
      _pending[id] = e;
    });
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // An action keeps a snackbar on screen unless told otherwise.
          persist: false,
          content: Text(
            l10n.historyRemoved(
              displayEpisodeTitle(e.podcastTitle, e.episodeTitle),
            ),
          ),
          action: SnackBarAction(
            label: l10n.historyUndo,
            onPressed: () {
              _pending.remove(id);
              if (mounted) setState(() => _dismissed.remove(id));
            },
          ),
        ),
      ).closed.then((_) => _commit(e));
  }

  /// Removes [e] for good, unless Undo took it out of the pending ones.
  Future<void> _commit(HistoryEntry e) async {
    final id = _id(e);
    if (_pending.remove(id) == null) return;
    try {
      await _history.remove(e.feedUrl, e.guid);
    } catch (_) {
      if (mounted) setState(() => _dismissed.remove(id));
    }
  }

  Future<void> _clear(int count) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.historyClearTitle),
        content: Text(l10n.historyClearBody(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.historyClear),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await _history.clear();
  }

  bool _matches(HistoryEntry e, String? feed) {
    if (feed != null && normalizeFeedUrl(e.feedUrl).toString() != feed) {
      return false;
    }
    final q = foldForSearch(_query.trim());
    if (q.isEmpty) return true;
    return foldForSearch(e.episodeTitle).contains(q) ||
        foldForSearch(e.podcastTitle).contains(q);
  }

  String _dayLabel(AppLocalizations l10n, String locale, DateTime day) {
    final now = widget.clock().toLocal();
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) return l10n.historyToday;
    // Calendar arithmetic, not 24 hours: a day can be 23 or 25 hours long.
    if (day == DateTime(now.year, now.month, now.day - 1)) {
      return l10n.historyYesterday;
    }
    return DateFormat.yMMMMd(locale).format(day);
  }

  /// The filter icon: by podcast (only with several podcasts, or while a
  /// filter is on). Filters only; Clear history is in [_overflow].
  Widget? _filterMenu(
    AppLocalizations l10n,
    Map<String, String> podcasts,
    String? feed,
  ) {
    if (podcasts.length < 2 && feed == null) return null;
    final sorted = podcasts.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return PopupMenuButton<String>(
      key: const ValueKey('history-filter'),
      tooltip: l10n.historyFilter,
      icon: Icon(feed == null ? Icons.filter_list : Icons.filter_list_alt),
      onSelected: (value) => unawaited(
        ref
            .read(screenPreferencesRepositoryProvider)
            .setHistoryFeed(value.isEmpty ? null : value),
      ),
      itemBuilder: (_) => [
        CheckedPopupMenuItem<String>(
          value: '',
          checked: feed == null,
          child: Text(l10n.historyAllPodcasts),
        ),
        for (final MapEntry(key: key, value: title) in sorted)
          CheckedPopupMenuItem<String>(
            value: key,
            checked: feed == key,
            child: Text(title),
          ),
      ],
    );
  }

  /// The overflow menu: Clear history, apart from the filter.
  Widget _overflow(AppLocalizations l10n, int count) => PopupMenuButton<bool>(
    key: const ValueKey('history-overflow'),
    tooltip: l10n.historyOptions,
    icon: const Icon(Icons.more_horiz),
    onSelected: (_) => unawaited(_clear(count)),
    itemBuilder: (_) => [
      PopupMenuItem<bool>(value: true, child: Text(l10n.historyClear)),
    ],
  );

  Widget _dayLabelRow(BuildContext context, String text) {
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.xl,
        BhcSpacing.edge,
        BhcSpacing.xs,
      ),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: colors.muted, letterSpacing: 1.2),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    // Rebuild when the remembered filter changes.
    ref.watch(screenPreferencesProvider);
    final history = ref.watch(historyProvider);
    final loading = !history.hasValue && !history.hasError;
    final all = history.value ?? const <HistoryEntry>[];
    _dismissed.retainAll({for (final e in all) _id(e)});
    final entries = [
      for (final e in all)
        if (!_dismissed.contains(_id(e))) e,
    ];
    final podcasts = <String, String>{
      for (final e in entries.reversed)
        normalizeFeedUrl(e.feedUrl).toString(): e.podcastTitle,
    };
    final stored = _feed;
    final feed = stored != null && podcasts.containsKey(stored) ? stored : null;
    final shown = entries.where((e) => _matches(e, feed)).toList();

    final rows = <Widget>[];
    DateTime? lastDay;
    for (final e in shown) {
      final at = e.listenedAt.toLocal();
      final day = DateTime(at.year, at.month, at.day);
      if (day != lastDay) {
        lastDay = day;
        rows.add(_dayLabelRow(context, _dayLabel(l10n, locale, day)));
      }
      rows.add(
        _HistoryTile(
          key: ValueKey(_id(e)),
          entry: e,
          time: DateFormat.jm(locale).format(at),
          onRemove: () => _remove(e),
        ),
      );
    }

    final header = widget.header;
    final actions = <Widget>[
      if (entries.isNotEmpty) ...[
        ?_filterMenu(l10n, podcasts, feed),
        _overflow(l10n, entries.length),
      ],
    ];
    final search = FilledSearchField(
      controller: _search,
      hint: l10n.historySearchHint,
      onChanged: (q) => setState(() => _query = q),
    );
    return SliverMainAxisGroup(
      slivers: [
        if (header != null) SliverToBoxAdapter(child: header(context, actions)),
        if (loading)
          const SliverToBoxAdapter(
            child: SizedBox(height: 240, child: CollectionLoading()),
          )
        else if (entries.isEmpty)
          SliverToBoxAdapter(
            child: EmptyState(
              icon: Icons.history,
              title: l10n.historyEmpty,
              hint: l10n.historyEmptyHint,
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: header != null
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BhcSpacing.edge,
                    ),
                    child: search,
                  )
                : Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: BhcSpacing.edge,
                      end: BhcSpacing.sm,
                      top: BhcSpacing.md,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: search),
                        ...actions,
                      ],
                    ),
                  ),
          ),
          if (shown.isEmpty)
            SliverToBoxAdapter(child: NoMatchLine(l10n.historyNoMatches)),
          SliverList(delegate: SliverChildListDelegate(rows)),
        ],
      ],
    );
  }
}

class _HistoryTile extends ConsumerWidget {
  const _HistoryTile({
    super.key,
    required this.entry,
    required this.time,
    required this.onRemove,
  });

  final HistoryEntry entry;
  final String time;
  final VoidCallback onRemove;

  /// The podcast of the entry; for a file of My files its album (or artist),
  /// else "My files".
  String _source(BuildContext context) =>
      isLocalFeedUrl(entry.feedUrl) && entry.podcastTitle.trim().isEmpty
      ? AppLocalizations.of(context).myFilesTitle
      : entry.podcastTitle;

  Future<void> _showMenu(BuildContext context, WidgetRef ref, {Offset? at}) {
    final l10n = AppLocalizations.of(context);
    return showEpisodeActionsMenu(
      context,
      ref,
      podcast: entry.podcast,
      episode: entry.episode,
      at: at,
      leading: [
        EpisodeMenuItem(label: l10n.historyRemove, onSelected: onRemove),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Dismissible(
      key: ValueKey('dismiss-${entry.feedUrl}|${entry.guid}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: theme.colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(Icons.delete, color: theme.colorScheme.onErrorContainer),
      ),
      onDismissed: (_) => onRemove(),
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          // A right-click opens the menu at the pointer, like a long press.
          onSecondaryTapUp: (details) =>
              unawaited(_showMenu(context, ref, at: details.globalPosition)),
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.symmetric(
              horizontal: BhcSpacing.edge,
              vertical: BhcSpacing.xs,
            ),
            leading: CoverImage(
              url: entry.imageUrl ?? entry.storedPodcast?.imageUrl,
              size: 56,
              radius: BhcShapes.of(context).row,
            ),
            title: Text(
              displayEpisodeTitle(entry.podcastTitle, entry.episodeTitle),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: BhcTypography.of(context).display,
                fontWeight: BhcType.medium,
                fontSize: 15,
                height: 1.25,
                color: colors.text,
              ),
            ),
            subtitle: Text(
              '${_source(context)} · $time',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
            // A file of My files has no detail screen: a tap plays it.
            onTap: () => unawaited(
              isLocalFeedUrl(entry.feedUrl)
                  ? ref
                        .read(queueAdvancerProvider)
                        .playNow(entry.podcast, entry.episode)
                  : openEpisodeDetail(context, entry.podcast, entry.episode),
            ),
            onLongPress: () => unawaited(_showMenu(context, ref)),
          ),
        ),
      ),
    );
  }
}
