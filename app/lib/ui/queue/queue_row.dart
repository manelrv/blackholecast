import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/queue_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/episode_actions_menu.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart';

/// One queued episode (S6): drag handle, thumbnail, title without the
/// repeated podcast name, podcast, meta line, progress when started. A tap
/// opens its detail screen; the long-press and right-click menu has Move to
/// end and Remove, then the episode actions (S9).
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

  Future<void> _showMenu(BuildContext context, WidgetRef ref, {Offset? at}) {
    final l10n = AppLocalizations.of(context);
    return showEpisodeActionsMenu(
      context,
      ref,
      podcast: entry.podcast,
      episode: entry.episode,
      at: at,
      inQueue: true,
      leading: [
        EpisodeMenuItem(
          label: l10n.queueMenuMoveToEnd,
          onSelected: () => ref
              .read(queueRepositoryProvider)
              .addLast(entry.podcast, entry.episode),
        ),
        EpisodeMenuItem(label: l10n.queueMenuRemove, onSelected: onRemove),
      ],
    );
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
            radius: BhcShapes.of(context).row,
          ),
          title: Text(
            displayEpisodeTitle(entry.podcast.title, episode.title),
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
          // A file of My files has no detail screen: a tap plays it.
          onTap: () => unawaited(
            isLocalFeedUrl(entry.podcast.feedUrl)
                ? ref
                      .read(queueAdvancerProvider)
                      .playNow(entry.podcast, episode)
                : openEpisodeDetail(context, entry.podcast, episode),
          ),
          onLongPress: () => unawaited(_showMenu(context, ref)),
        ),
      ),
    );
  }
}
