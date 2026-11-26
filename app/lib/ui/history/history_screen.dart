import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/listening_history.dart';
import '../../domain/listening_stats.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_detail_screen.dart';
import '../stats/stats_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/filled_search_field.dart';

/// The listening history (S2, S3, S8): every episode listened to, across all
/// podcasts, last listen first and grouped by day. A summary card shows this
/// week's listening time and opens the statistics. Tap opens the episode
/// detail (from the snapshot when the episode is no longer stored), a search
/// box and a podcast filter narrow the list, a swipe or the long-press menu
/// removes one entry (with Undo), and "Clear history" in the menu removes them all behind a
/// confirmation. Removing never touches the listening progress or downloads.

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key, this.clock = DateTime.now});

  /// The current time, for the Today and Yesterday headers.
  final DateTime Function() clock;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

enum _MenuAction { clear }

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _search = TextEditingController();
  var _query = '';

  /// The normalized feed URL of the podcast filter; null shows every podcast.
  String? _feed;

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

  bool _matches(HistoryEntry e) {
    if (_feed != null && normalizeFeedUrl(e.feedUrl).toString() != _feed) {
      return false;
    }
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return e.episodeTitle.toLowerCase().contains(q) ||
        e.podcastTitle.toLowerCase().contains(q);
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

  Widget _header(
    BuildContext context,
    AppLocalizations l10n,
    Map<String, String> podcasts,
    int count,
  ) {
    final canPop = Navigator.of(context).canPop();
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        canPop ? BhcSpacing.sm : BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.sm,
        BhcSpacing.md,
      ),
      child: Row(
        children: [
          if (canPop) const BackButton(),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                l10n.historyTitle,
                key: const ValueKey('history-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.displayMedium
                    ?.copyWith(fontSize: 30),
              ),
            ),
          ),
          if (count > 0) _menu(l10n, podcasts, count),
        ],
      ),
    );
  }

  /// The quiet menu: filter by podcast (when there are several) and Clear.
  Widget _menu(AppLocalizations l10n, Map<String, String> podcasts, int count) {
    final sorted = podcasts.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return PopupMenuButton<Object>(
      tooltip: l10n.historyOptions,
      icon: Icon(_feed == null ? Icons.filter_list : Icons.filter_list_alt),
      onSelected: (value) {
        if (value == _MenuAction.clear) {
          unawaited(_clear(count));
        } else {
          final feed = value as String;
          setState(() => _feed = feed.isEmpty ? null : feed);
        }
      },
      itemBuilder: (_) => [
        if (podcasts.length > 1) ...[
          CheckedPopupMenuItem<Object>(
            value: '',
            checked: _feed == null,
            child: Text(l10n.historyAllPodcasts),
          ),
          for (final MapEntry(key: feed, value: title) in sorted)
            CheckedPopupMenuItem<Object>(
              value: feed,
              checked: _feed == feed,
              child: Text(title),
            ),
          const PopupMenuDivider(),
        ],
        PopupMenuItem<Object>(
          value: _MenuAction.clear,
          child: Text(l10n.historyClear),
        ),
      ],
    );
  }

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
    final all = ref.watch(historyProvider).value ?? const <HistoryEntry>[];
    _dismissed.retainAll({for (final e in all) _id(e)});
    final entries = [
      for (final e in all)
        if (!_dismissed.contains(_id(e))) e,
    ];
    final podcasts = <String, String>{
      for (final e in entries.reversed)
        normalizeFeedUrl(e.feedUrl).toString(): e.podcastTitle,
    };
    if (_feed != null && !podcasts.containsKey(_feed)) _feed = null;
    final shown = entries.where(_matches).toList();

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

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
          children: [
            _header(context, l10n, podcasts, entries.length),
            _WeekSummary(clock: widget.clock),
            if (entries.isEmpty)
              _EmptyHistory(l10n: l10n)
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BhcSpacing.edge,
                ),
                child: FilledSearchField(
                  controller: _search,
                  hint: l10n.historySearchHint,
                  onChanged: (q) => setState(() => _query = q),
                ),
              ),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(BhcSpacing.xl),
                  child: Text(
                    l10n.historyNoMatches,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: BhcColors.of(context).muted),
                  ),
                ),
              ...rows,
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.xxl * 2,
        BhcSpacing.edge,
        BhcSpacing.xl,
      ),
      child: Column(
        children: [
          Icon(Icons.history, size: 48, color: colors.muted),
          const SizedBox(height: BhcSpacing.lg),
          Text(
            l10n.historyEmpty,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: BhcSpacing.sm),
          Text(
            l10n.historyEmptyHint,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.muted),
          ),
        ],
      ),
    );
  }
}

/// "This week · 5 h 12 min": the listening time of the current calendar week
/// from the statistics; nothing while the week has no time. Opens Statistics.
class _WeekSummary extends ConsumerWidget {
  const _WeekSummary({required this.clock});

  final DateTime Function() clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final now = clock().toLocal();
    final (from, to) = statsWeekBounds(
      DateTime(now.year, now.month, now.day),
      MaterialLocalizations.of(context).firstDayOfWeekIndex,
    );
    final listened = ref
        .watch(listeningStatsProvider((from, to, StatsBucket.day)))
        .value
        ?.total
        .listened;
    if (listened == null || listened <= Duration.zero) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        0,
        BhcSpacing.edge,
        BhcSpacing.md,
      ),
      child: Material(
        key: const ValueKey('history-summary'),
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(BhcRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => StatsScreen(clock: clock)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.lg,
              vertical: BhcSpacing.md,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.historyThisWeek(formatStatsDuration(l10n, listened)),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontFamily: BhcType.display,
                      fontWeight: BhcType.medium,
                      color: colors.text,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _RowAction { remove }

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

  Future<void> _showMenu(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final action = await showMenu<_RowAction>(
      context: context,
      position: RelativeRect.fromRect(
        origin & box.size,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: _RowAction.remove,
          child: Text(l10n.historyRemove),
        ),
      ],
    );
    if (action == _RowAction.remove) onRemove();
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
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.xs,
          ),
          leading: CoverImage(
            url: entry.imageUrl ?? entry.storedPodcast?.imageUrl,
            size: 56,
            radius: BhcRadius.row,
          ),
          title: Text(
            displayEpisodeTitle(entry.podcastTitle, entry.episodeTitle),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontFamily: BhcType.display,
              fontWeight: BhcType.medium,
              fontSize: 15,
              height: 1.25,
              color: colors.text,
            ),
          ),
          subtitle: Text(
            '${entry.podcastTitle} · $time',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
          onTap: () => unawaited(
            openEpisodeDetail(context, entry.podcast, entry.episode),
          ),
          onLongPress: () => unawaited(_showMenu(context)),
        ),
      ),
    );
  }
}
