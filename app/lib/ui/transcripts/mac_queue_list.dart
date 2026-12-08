import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';

/// A Mac not seen for longer than this is "not connected" (S13).
const macOfflineAfter = Duration(days: 3);

/// What another device knows about the Mac's queue (design 02, frames c and
/// e): "Queued on your Mac · N", the episodes (title and podcast) and, under
/// the heading, "Waiting for your Mac" or, when the Mac was last seen more than
/// three days ago, "Mac not connected for N days" and "Last seen: `date`". Built from
/// `macQueueEstimateProvider` (inferred, S13); nothing when it is empty, which
/// is always the case on the Mac itself.
class MacQueueList extends ConsumerWidget {
  const MacQueueList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(macQueueEstimateProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final seen = ref.watch(macLastSeenProvider);
    final now = ref.read(homeClockProvider)();
    final away = seen == null ? Duration.zero : now.difference(seen);
    final offline = away > macOfflineAfter;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return Padding(
      key: const ValueKey('mac-queue'),
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.macQueueTitle(items.length),
                  style: theme.textTheme.titleSmall,
                ),
                if (offline) ...[
                  Text(
                    l10n.macQueueOffline(away.inDays),
                    key: const ValueKey('mac-queue-offline'),
                    style: muted,
                  ),
                  Text(
                    l10n.macQueueLastSeen(
                      DateFormat.MMMd(
                        Localizations.localeOf(context).toString(),
                      ).add_jm().format(seen!.toLocal()),
                    ),
                    key: const ValueKey('mac-queue-last-seen'),
                    style: muted,
                  ),
                ] else
                  Text(l10n.macQueueWaiting, style: muted),
              ],
            ),
          ),
          for (final item in items)
            ListTile(
              key: ValueKey('mac-queue-row-${item.episode.guid}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: BhcSpacing.edge,
                vertical: BhcSpacing.xs,
              ),
              leading: CoverImage(
                url: item.episode.imageUrl ?? item.podcast.imageUrl,
                size: 48,
                radius: BhcShapes.of(context).row,
              ),
              title: Text(
                item.episode.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                item.podcast.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ),
        ],
      ),
    );
  }
}
