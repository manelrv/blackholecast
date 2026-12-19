import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart' show EpisodeState;
import '../../domain/my_files_auto_delete.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files_auto_delete.dart';
import '../../state/providers.dart';
import '../episode/episode_notes_parts.dart' show isLoadedEpisode;
import '../settings/settings_screen.dart' show openSettingsAtMyFilesDeletion;
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';
import 'my_file_row.dart';

/// "Will be deleted soon" (I42, S9), at the top of My files above any
/// grouping: the unplayed files the automatic deletion takes within a week,
/// each with its days left and Keep, and a link to the settings. Not a group:
/// always open. The files also stay in their place in the list.
class MyFilesSoonSection extends ConsumerWidget {
  const MyFilesSoonSection({
    super.key,
    required this.entries,
    required this.states,
  });

  final List<SoonDeleted> entries;
  final Map<String, EpisodeState> states;

  Future<void> _keep(
    BuildContext context,
    WidgetRef ref,
    SoonDeleted entry,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    await ref.read(myFilesAutoDeleteProvider).keep(entry.file.id);
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.myFilesSoonKept(entry.file.displayTitle))),
    );
  }

  /// The player holds this file now: it is never deleted while it does.
  bool _isLoaded(WidgetRef ref, SoonDeleted entry) => isLoadedEpisode(
    ref.watch(playbackStateProvider).value,
    entry.file.podcast,
    entry.file.episode,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final shapes = BhcShapes.of(context);
    final age =
        ref.watch(autoDeleteSettingsProvider).value?.unplayed.age?.inDays ?? 0;
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: DecoratedBox(
        key: const ValueKey('my-files-soon'),
        decoration: BoxDecoration(
          color: colors.raised,
          borderRadius: BorderRadius.circular(shapes.card),
          border: Border.all(color: colors.text),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BhcSpacing.md,
                BhcSpacing.sm,
                BhcSpacing.sm,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              l10n.myFilesSoonTitle,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontFamily: BhcTypography.of(context).display,
                                fontWeight: BhcType.medium,
                              ),
                            ),
                          ),
                          const SizedBox(width: BhcSpacing.sm),
                          Text(
                            '${entries.length}',
                            key: const ValueKey('my-files-soon-count'),
                            style: small,
                          ),
                        ],
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('my-files-soon-settings'),
                    onPressed: () =>
                        unawaited(openSettingsAtMyFilesDeletion(context)),
                    child: Text(l10n.myFilesSoonSettings),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BhcSpacing.md,
                0,
                BhcSpacing.md,
                BhcSpacing.sm,
              ),
              child: Text(l10n.myFilesSoonExplanation(age), style: small),
            ),
            for (final entry in entries) ...[
              Divider(height: 1, color: colors.hairline),
              MyFileRow(
                key: ValueKey('my-soon-row-${entry.file.id}'),
                file: entry.file,
                state: states[entry.file.id],
                keyPrefix: 'my-soon-file',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  BhcSpacing.edge,
                  0,
                  BhcSpacing.sm,
                  BhcSpacing.xs,
                ),
                child: Row(
                  children: [
                    Icon(Icons.schedule, size: 15, color: colors.text),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        entry.due && _isLoaded(ref, entry)
                            ? l10n.myFilesSoonDueWhenReleased
                            : l10n.myFilesSoonDue(entry.daysLeft),
                        key: ValueKey('my-files-soon-due-${entry.file.id}'),
                        style: small?.copyWith(
                          color: colors.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      key: ValueKey('my-files-keep-${entry.file.id}'),
                      onPressed: () => unawaited(_keep(context, ref, entry)),
                      child: Text(l10n.myFilesSoonKeep),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
