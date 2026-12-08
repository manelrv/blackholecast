import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart';
import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_folder_icons.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import 'folder_screen.dart';

/// The new episodes in the podcasts of [entry] at [now] (see
/// [newEpisodeCount]), by the played / started / archived [states].
int folderNewEpisodes(
  FolderEntry entry,
  Map<EpisodeRef, EpisodeState> states,
  DateTime now,
) {
  var total = 0;
  for (final podcast in entry.podcasts) {
    final byGuid = <String, EpisodeState>{};
    for (final e in podcast.episodes) {
      final state = states[EpisodeRef(podcast.feedUrl, e.guid)];
      if (state != null) byGuid[e.guid] = state;
    }
    total += newEpisodeCount(podcast, byGuid, now);
  }
  return total;
}

/// A folder in the library (D24): a 2x2 mosaic of the covers of its first
/// four podcasts, the folder icon in its colour and name, how many podcasts it
/// holds and how many new episodes they have. Tap opens the folder.
class FolderCard extends ConsumerWidget {
  const FolderCard({super.key, required this.entry, this.now});

  final FolderEntry entry;
  final DateTime Function()? now;

  /// The height of the text under the mosaic at the current text scale.
  static double textHeight(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return 8 + scaler.scale(14 * 1.2) + 2 + scaler.scale(12 * 1.4) + 2;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final folder = entry.folder;
    final states = ref.watch(folderStatesProvider);
    final fresh = folderNewEpisodes(
      entry,
      states,
      now?.call() ?? DateTime.now(),
    );
    final count = l10n.folderPodcastCount(entry.podcasts.length);
    final tone = colors.listMarker(folder.colour);
    return Semantics(
      label: l10n.folderCardLabel(folder.name, count),
      button: true,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('folder-${folder.id}'),
        borderRadius: BorderRadius.circular(BhcShapes.of(context).row),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => FolderScreen(folderId: folder.id, now: now),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) =>
                  _Mosaic(podcasts: entry.podcasts, size: constraints.maxWidth),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(BhcFolderIcons.icon(folder.icon), size: 18, color: tone),
                const SizedBox(width: BhcSpacing.xs),
                Expanded(
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontSize: 14,
                      height: 1.2,
                      fontWeight: BhcType.medium,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Flexible(
                  child: Text(
                    count,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      height: 1.4,
                    ),
                  ),
                ),
                if (fresh > 0) ...[
                  const SizedBox(width: BhcSpacing.sm),
                  // In the text colour, not amber: it marks neither progress
                  // nor the primary action (accent rule).
                  Text(
                    l10n.folderNewEpisodes(fresh),
                    key: ValueKey('folder-new-${folder.id}'),
                    maxLines: 1,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.text,
                      height: 1.4,
                      fontWeight: BhcType.medium,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The 2x2 mosaic: the covers of the first four podcasts, plain tiles for the
/// missing ones.
class _Mosaic extends StatelessWidget {
  const _Mosaic({required this.podcasts, required this.size});

  final List<Podcast> podcasts;
  final double size;

  static const _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final cell = (size - _gap) / 2;
    Widget tile(int i) => i < podcasts.length
        ? CoverImage(
            url: podcasts[i].imageUrl,
            size: cell,
            radius: BhcShapes.of(context).cell,
          )
        : Container(
            width: cell,
            height: cell,
            decoration: BoxDecoration(
              color: colors.raised,
              borderRadius: BorderRadius.circular(BhcShapes.of(context).cell),
            ),
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(BhcShapes.of(context).tile),
      child: SizedBox(
        width: size,
        height: size,
        child: Column(
          children: [
            Row(
              children: [
                tile(0),
                const SizedBox(width: _gap),
                tile(1),
              ],
            ),
            const SizedBox(height: _gap),
            Row(
              children: [
                tile(2),
                const SizedBox(width: _gap),
                tile(3),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
