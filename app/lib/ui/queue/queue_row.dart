import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/queue_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/transcribe_episode.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart';

enum _RowAction {
  notes,
  playNext,
  moveToEnd,
  remove,
  markPlayed,
  archive,
  transcribe,
}

/// One queued episode (S6): drag handle, thumbnail, title without the
/// repeated podcast name, podcast, meta line, progress when started. A tap
/// opens its detail screen; the long-press menu has Play next, Move to end, Remove,
/// Mark as played and Archive.
class QueueRow extends ConsumerWidget {
  const QueueRow({
    super.key,
    required this.entry,
    required this.index,
    required this.onRemove,
  });

  final QueueEntry entry;
  final int index;

  /// Removes the entry (with the screen's Undo snackbar).
  final VoidCallback onRemove;

  Future<void> _showMenu(
    BuildContext context,
    WidgetRef ref, {
    Offset? at,
  }) async {
    final l10n = AppLocalizations.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final canTranscribe = await canTranscribeEpisode(
      ref,
      entry.podcast,
      entry.episode,
    );
    if (!context.mounted) return;
    final action = await showMenu<_RowAction>(
      context: context,
      position: RelativeRect.fromRect(
        // A right-click opens at the pointer, a long press at the row.
        at == null ? origin & box.size : overlay.globalToLocal(at) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: _RowAction.playNext,
          child: Text(l10n.episodeMenuPlayNext),
        ),
        PopupMenuItem(
          value: _RowAction.moveToEnd,
          child: Text(l10n.queueMenuMoveToEnd),
        ),
        PopupMenuItem(
          value: _RowAction.remove,
          child: Text(l10n.queueMenuRemove),
        ),
        PopupMenuItem(
          value: _RowAction.markPlayed,
          child: Text(l10n.episodeMenuMarkPlayed),
        ),
        PopupMenuItem(
          value: _RowAction.archive,
          child: Text(l10n.episodeMenuArchive),
        ),
        if (canTranscribe)
          PopupMenuItem(
            value: _RowAction.transcribe,
            child: Text(l10n.transcribeEpisodeAction),
          ),
        PopupMenuItem(
          value: _RowAction.notes,
          child: Text(l10n.episodeMenuDetails),
        ),
      ],
    );
    if (action == null || !context.mounted) return;
    final queue = ref.read(queueRepositoryProvider);
    final states = ref.read(episodeStateRepositoryProvider);
    final feed = entry.podcast.feedUrl;
    final guid = entry.episode.guid;
    switch (action) {
      case _RowAction.playNext:
        await queue.playNext(entry.podcast, entry.episode);
      case _RowAction.moveToEnd:
        await queue.addLast(entry.podcast, entry.episode);
      case _RowAction.remove:
        onRemove();
      case _RowAction.markPlayed:
        await states.markPlayed(feed, guid);
      case _RowAction.archive:
        await states.archive(feed, guid);
      case _RowAction.notes:
        await openEpisodeDetail(context, entry.podcast, entry.episode);
      case _RowAction.transcribe:
        await transcribeEpisode(context, ref, entry.podcast, entry.episode);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final episode = entry.episode;
    final state =
        ref
            .watch(episodeStatesProvider(entry.podcast.feedUrl))
            .value?[episode.guid] ??
        const EpisodeState();
    final meta = episodeLengthText(l10n, episode, state);
    final fraction = episodeProgressFraction(episode, state);
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        // A right-click opens the menu at the pointer, like a long press.
        onSecondaryTapUp: (details) =>
            unawaited(_showMenu(context, ref, at: details.globalPosition)),
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.only(
            start: BhcSpacing.edge,
            end: BhcSpacing.sm,
            top: BhcSpacing.xs,
            bottom: BhcSpacing.xs,
          ),
          leading: CoverImage(
            url: episode.imageUrl ?? entry.podcast.imageUrl,
            size: 56,
            radius: BhcRadius.row,
          ),
          title: Text(
            displayEpisodeTitle(entry.podcast.title, episode.title),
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
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.podcast.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
              if (meta != null) Text(meta, style: muted),
              if (fraction != null)
                Padding(
                  padding: const EdgeInsets.only(top: BhcSpacing.xs),
                  child: EpisodeProgressBar(value: fraction),
                ),
            ],
          ),
          trailing: ReorderableDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.all(BhcSpacing.sm),
              child: Icon(
                Icons.drag_handle,
                color: colors.muted,
                semanticLabel: l10n.queueReorder,
              ),
            ),
          ),
          onTap: () =>
              unawaited(openEpisodeDetail(context, entry.podcast, episode)),
          onLongPress: () => unawaited(_showMenu(context, ref)),
        ),
      ),
    );
  }
}
