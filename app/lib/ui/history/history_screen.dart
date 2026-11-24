import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/listening_history.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/mini_player.dart';
import '../widgets/cover_image.dart';

/// The listening history (S2, S3): every episode listened to, across all
/// podcasts, last listen first and grouped by day. Tap plays (from the
/// snapshot when the episode is no longer stored), a search box and a podcast
/// filter narrow the list, a swipe or the row menu removes one entry, and
/// "Clear history" removes them all behind a confirmation. Removing never
/// touches the listening progress or downloads.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key, this.clock = DateTime.now});

  /// The current time, for the Today and Yesterday headers.
  final DateTime Function() clock;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

enum _RowAction { remove }

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _search = TextEditingController();
  var _query = '';

  /// The normalized feed URL of the podcast filter; null shows every podcast.
  String? _feed;

  /// Rows swiped away: they leave the tree in the same frame, before the
  /// repository reports the removal.
  final _dismissed = <String>{};

  static String _id(HistoryEntry e) =>
      '${normalizeFeedUrl(e.feedUrl)}|${e.guid}';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _remove(HistoryEntry e) async {
    final id = _id(e);
    setState(() => _dismissed.add(id));
    try {
      await ref.read(historyRepositoryProvider).remove(e.feedUrl, e.guid);
    } catch (_) {
      if (mounted) setState(() => _dismissed.remove(id));
    }
  }

  Future<void> _clear(int count) async {
    final l10n = AppLocalizations.of(context);
    final history = ref.read(historyRepositoryProvider);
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
    if (confirmed ?? false) await history.clear();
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
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Text(
              _dayLabel(l10n, locale, day),
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ),
        );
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
      appBar: AppBar(
        title: Text(l10n.historyTitle),
        actions: [
          if (podcasts.length > 1)
            PopupMenuButton<String>(
              tooltip: l10n.historyFilterPodcast,
              icon: Icon(
                _feed == null ? Icons.filter_list : Icons.filter_list_alt,
              ),
              initialValue: _feed ?? '',
              onSelected: (feed) =>
                  setState(() => _feed = feed.isEmpty ? null : feed),
              itemBuilder: (_) => [
                PopupMenuItem(value: '', child: Text(l10n.historyAllPodcasts)),
                for (final MapEntry(key: feed, value: title)
                    in (podcasts.entries.toList()..sort(
                      (a, b) => a.value.toLowerCase().compareTo(
                        b.value.toLowerCase(),
                      ),
                    )))
                  PopupMenuItem(value: feed, child: Text(title)),
              ],
            ),
          if (entries.isNotEmpty)
            IconButton(
              tooltip: l10n.historyClear,
              icon: const Icon(Icons.delete_sweep),
              onPressed: () => unawaited(_clear(entries.length)),
            ),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
      body: entries.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.history, size: 48),
                    const SizedBox(height: 16),
                    Text(
                      l10n.historyEmpty,
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(l10n.historyEmptyHint, textAlign: TextAlign.center),
                  ],
                ),
              ),
            )
          : ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: TextField(
                    controller: _search,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: l10n.historySearchHint,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (q) => setState(() => _query = q),
                  ),
                ),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      l10n.historyNoMatches,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ...rows,
              ],
            ),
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
  final Future<void> Function() onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Dismissible(
      key: ValueKey('dismiss-${entry.feedUrl}|${entry.guid}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: Theme.of(context).colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(
          Icons.delete,
          color: Theme.of(context).colorScheme.onErrorContainer,
        ),
      ),
      onDismissed: (_) => unawaited(onRemove()),
      child: ListTile(
        leading: CoverImage(
          url: entry.imageUrl ?? entry.storedPodcast?.imageUrl,
          size: 48,
        ),
        title: Text(
          entry.episodeTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${entry.podcastTitle} · $time',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: PopupMenuButton<_RowAction>(
          tooltip: l10n.episodeOptions,
          onSelected: (_) => unawaited(onRemove()),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: _RowAction.remove,
              child: Text(l10n.historyRemove),
            ),
          ],
        ),
        onTap: () => ref.read(episodeTapProvider)(entry.podcast, entry.episode),
      ),
    );
  }
}
