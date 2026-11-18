import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/queue_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../widgets/cover_image.dart';

/// The Up Next queue (S5): what plays now, then the queued episodes, which can
/// be reordered with the drag handle, swiped away (with undo) or cleared.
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

  @override
  void initState() {
    super.initState();
    _items = ref.read(queueProvider).value ?? const [];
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

  @override
  Widget build(BuildContext context) {
    ref.listen(queueProvider, (_, next) {
      final entries = next.value;
      if (entries != null) setState(() => _items = entries);
    });
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final playing = ref.watch(playbackStateProvider).value;
    final nowEpisode = playing?.episode;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.queueTitle),
        actions: [
          IconButton(
            tooltip: l10n.queueClear,
            icon: const Icon(Icons.clear_all),
            onPressed: _items.isEmpty ? null : _confirmClear,
          ),
        ],
      ),
      body: Column(
        children: [
          if (nowEpisode != null) ...[
            _SectionHeader(l10n.playerNowPlaying),
            ListTile(
              leading: CoverImage(
                url: nowEpisode.imageUrl ?? playing?.podcast?.imageUrl,
                size: 48,
              ),
              title: Text(
                nowEpisode.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(playing?.podcast?.title ?? ''),
            ),
            const Divider(height: 1),
          ],
          Expanded(
            child: _items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.queue_music,
                            size: 48,
                            color: theme.colorScheme.outline,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            l10n.queueEmpty,
                            style: theme.textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            l10n.queueEmptyHint,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    children: [
                      _SectionHeader(l10n.queueUpNext(_items.length)),
                      Expanded(
                        child: ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          itemCount: _items.length,
                          onReorderItem: _reorder,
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
                              child: _QueueRow(entry: entry, index: index),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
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

class _QueueRow extends ConsumerWidget {
  const _QueueRow({required this.entry, required this.index});

  final QueueEntry entry;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final episode = entry.episode;
    final state =
        ref
            .watch(episodeStatesProvider(entry.podcast.feedUrl))
            .value?[episode.guid] ??
        const EpisodeState();
    final time = _time(l10n, episode.duration, state);
    return Material(
      child: ListTile(
        leading: CoverImage(
          url: episode.imageUrl ?? entry.podcast.imageUrl,
          size: 48,
        ),
        title: Text(
          episode.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.podcast.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (time != null) Text(time),
          ],
        ),
        trailing: ReorderableDragStartListener(
          index: index,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(Icons.drag_handle, semanticLabel: l10n.queueReorder),
          ),
        ),
        onTap: () => ref.read(episodeTapProvider).call(entry.podcast, episode),
      ),
    );
  }

  /// The time left once the episode was started, else its duration.
  static String? _time(
    AppLocalizations l10n,
    Duration? duration,
    EpisodeState state,
  ) {
    if (duration == null || duration <= Duration.zero) return null;
    final position = state.position;
    if (!state.played && position > Duration.zero) {
      final left = duration - position;
      final minutes = left <= Duration.zero ? 1 : (left.inSeconds / 60).ceil();
      return l10n.episodeRemaining(minutes);
    }
    return formatDuration(duration);
  }
}
