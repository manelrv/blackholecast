import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import 'my_files_text.dart';

/// The feedback of adding files: which one is being copied, then how many
/// were added and why each refused file was not. The result of a batch with
/// no refusal goes away by itself; a refusal stays until dismissed.
class MyFilesImportCard extends ConsumerWidget {
  const MyFilesImportCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final state = ref.watch(myFilesImportProvider);
    final current = state.current;
    if (current == null && state.added == 0 && state.errors.isEmpty) {
      return const SizedBox.shrink();
    }
    final lines = [
      if (current != null)
        l10n.myFilesImportProgress(state.done + 1, state.total, current)
      else if (state.added > 0)
        l10n.myFilesImportDone(state.added),
      for (final e in state.errors) myFilesErrorText(l10n, e),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Semantics(
        liveRegion: true,
        container: true,
        child: DecoratedBox(
          key: const ValueKey('my-files-import'),
          decoration: BoxDecoration(
            color: colors.raised,
            borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
            border: Border.all(
              color: state.errors.isEmpty
                  ? colors.hairline
                  : theme.colorScheme.error,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(BhcSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: BhcSpacing.xs),
                    child: Text(line, style: theme.textTheme.bodyMedium),
                  ),
                if (current != null) ...[
                  const SizedBox(height: BhcSpacing.xs),
                  LinearProgressIndicator(
                    value: state.total == 0 ? null : state.done / state.total,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(
                      BhcShapes.of(context).bar,
                    ),
                    color: theme.colorScheme.primary,
                    backgroundColor: colors.ringTrack,
                  ),
                ] else
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      key: const ValueKey('my-files-import-dismiss'),
                      onPressed: ref
                          .read(myFilesImportProvider.notifier)
                          .dismiss,
                      child: Text(l10n.myFilesDismiss),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
