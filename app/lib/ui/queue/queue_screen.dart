import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/title_bar_inset.dart' show TitleBarScope;
import '../../domain/episode_state_repository.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/queue_repository.dart';
import '../../domain/up_next.dart';
import '../../l10n/generated/app_localizations.dart';
import 'queue_now_playing.dart';
import 'queue_row.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/empty_state.dart';
import '../widgets/episode_parts.dart';
import '../widgets/screen_header.dart';
import '../widgets/readable_width.dart';

/// "4 episodes · 3 h 12 min": the count and the total time left. A + marks a
/// lower bound (some lengths unknown); no known length, only the count.
String queueSummaryLine(
  AppLocalizations l10n,
  List<QueueEntry> items,
  Map<String, EpisodeState> Function(Podcast) statesOf,
) {
  final left = queueTimeLeft([
    for (final e in items)
      (e.episode, statesOf(e.podcast)[e.episode.guid] ?? const EpisodeState()),
  ]);
  if (left.total == Duration.zero && left.unknown > 0) {
    return l10n.queueSummaryCount(items.length);
  }
  final time = episodeLength(l10n, left.total);
  return l10n.queueSummary(
    items.length,
    left.unknown > 0 ? l10n.queueTimeAtLeast(time) : time,
  );
}

/// The Up Next queue (S6): a compact header with the total time left and a
/// quiet Clear, what plays now, then the queued episodes, which can be
/// reordered with the drag handle, swiped away (with undo), moved or removed
/// from the long-press menu, and a footer that says what plays after them.
class QueueScreen extends ConsumerStatefulWidget {
  const QueueScreen({super.key});

  @override
  ConsumerState<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends ConsumerState<QueueScreen> {
  /// The list on screen. It changes at once on a swipe or a drag (a dismissed
  /// row must leave the tree in the same frame) and is replaced by every
  /// emission of the repository.
  late List<QueueEntry> _items;

  /// Whether the repository has emitted yet: until then the queue is unknown,
  /// not empty.
  late bool _loaded;

  @override
  void initState() {
    super.initState();
    final queue = ref.read(queueProvider);
    _items = queue.value ?? const [];
    _loaded = queue.hasValue;
  }

  /// Runs a repository write; whatever happens, the list shown is the
  /// repository's again afterwards.
  Future<void> _write(Future<void> Function(QueueRepository) change) async {
    try {
      await change(ref.read(queueRepositoryProvider));
    } finally {
      if (mounted) {
        setState(() => _items = ref.read(queueProvider).value ?? _items);
      }
    }
  }

  /// [target] is the row's index once it has been taken out and put back, as
  /// `onReorderItem` reports it, which is what `QueueRepository.move` takes.
  void _reorder(int oldIndex, int target) {
    if (target == oldIndex) return;
    final list = [..._items];
    list.insert(target, list.removeAt(oldIndex));
    setState(() => _items = list);
    _write((queue) => queue.move(oldIndex, target));
  }

  void _remove(QueueEntry entry) {
    final index = _items.indexOf(entry);
    if (index < 0) return;
    setState(() => _items = [..._items]..removeAt(index));
    _write((queue) => queue.remove(entry.podcast, entry.episode));
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.queueRemoved(entry.episode.title)),
          action: SnackBarAction(
            label: l10n.queueUndo,
            onPressed: () => _undo(entry, index),
          ),
        ),
      );
  }

  /// Puts [entry] back at [index] (or last, if the queue is shorter now).
  void _undo(QueueEntry entry, int index) {
    final length = _items.length;
    _write((queue) async {
      if (index <= 0) {
        await queue.playNext(entry.podcast, entry.episode);
        return;
      }
      await queue.addLast(entry.podcast, entry.episode);
      if (index < length) await queue.move(length, index);
    });
  }

  Future<void> _confirmClear() async {
    final l10n = AppLocalizations.of(context);
    final count = _items.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.queueClearConfirmTitle),
        content: Text(l10n.queueClearConfirmBody(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.queueClearConfirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      setState(() => _items = const []);
      await _write((queue) => queue.clear());
    }
  }

  /// The quiet footer: what plays once the queue ends.
  String? _footer(
    AppLocalizations l10n,
    Map<String, EpisodeState> Function(Podcast) statesOf,
  ) {
    if (_items.isEmpty) return null;
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    if (!settings.autoplayQueue) return null;
    final last = _items.last;
    final key = normalizeFeedUrl(last.podcast.feedUrl);
    Podcast? stored;
    for (final p in ref.watch(subscriptionsProvider).value ?? const []) {
      if (normalizeFeedUrl(p.feedUrl) == key) stored = p;
    }
    final then = thenAfterQueue(
      continueWithPodcast: settings.continueWithPodcast,
      stored: stored,
      last: last.episode,
      states: stored == null ? const {} : statesOf(stored),
    );
    return then == null
        ? l10n.queueStops
        : l10n.queueThenNext(then.podcast.title);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(queueProvider, (_, next) {
      final entries = next.value;
      if (entries != null) {
        setState(() {
          _items = entries;
          _loaded = true;
        });
      }
    });
    final l10n = AppLocalizations.of(context);
    final playing = ref.watch(playbackStateProvider).value;
    Map<String, EpisodeState> statesOf(Podcast p) =>
        ref.watch(episodeStatesProvider(p.feedUrl)).value ?? const {};
    final summary = _items.isEmpty
        ? null
        : queueSummaryLine(l10n, _items, statesOf);
    final footer = _footer(l10n, statesOf);
    final header = ScreenHeader(
      title: l10n.queueTitle,
      titleKey: const ValueKey('queue-title'),
      subtitle: summary,
      subtitleKey: const ValueKey('queue-meta'),
      actions: [
        Tooltip(
          message: l10n.queueClear,
          child: TextButton(
            key: const ValueKey('queue-clear'),
            onPressed: _items.isEmpty ? null : _confirmClear,
            child: Text(l10n.queueClearAction),
          ),
        ),
      ],
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Above the shell on macOS the header is the title bar: the whole
            // window's width, not the readable column.
            if (TitleBarScope.inRowOf(context))
              header
            else
              ReadableWidth(child: header),
            if (playing?.episode != null)
              ReadableWidth(child: QueueNowPlaying(playback: playing!)),
            Expanded(
              child: _items.isEmpty
                  ? !_loaded
                        ? const CollectionLoading()
                        : EmptyState(
                            icon: Icons.queue_music,
                            title: l10n.queueEmpty,
                            hint: l10n.queueEmptyHint,
                          )
                  : ReadableInset(
                      builder: (context, inset) => ReorderableListView.builder(
                        padding: inset,
                        buildDefaultDragHandles: false,
                        itemCount: _items.length,
                        onReorderItem: _reorder,
                        footer: footer == null
                            ? null
                            : _Footer(
                                key: const ValueKey('queue-footer'),
                                footer,
                              ),
                        itemBuilder: (context, index) {
                          final entry = _items[index];
                          return Dismissible(
                            key: ValueKey(
                              '${normalizeFeedUrl(entry.podcast.feedUrl)}|'
                              '${entry.episode.guid}',
                            ),
                            background: const _SwipeBackground(
                              alignment: Alignment.centerLeft,
                            ),
                            secondaryBackground: const _SwipeBackground(
                              alignment: Alignment.centerRight,
                            ),
                            onDismissed: (_) => _remove(entry),
                            child: QueueRow(
                              entry: entry,
                              index: index,
                              onRemove: () => _remove(entry),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        BhcSpacing.xl,
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: BhcColors.of(context).muted),
      ),
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({required this.alignment});

  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.errorContainer,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
    );
  }
}
