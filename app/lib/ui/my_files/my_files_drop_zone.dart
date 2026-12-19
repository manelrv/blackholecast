import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import 'my_files_text.dart';

/// Where the user can drop audio files, on the platforms that take dropped
/// files (artboard 04): says so and lists the accepted formats (S11), and
/// lights up while files are dragged over the window. A drop works anywhere
/// in the window; this only shows it.
class MyFilesDropZone extends ConsumerWidget {
  const MyFilesDropZone({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final over = ref.watch(myFilesDropHoverProvider);
    final color = over ? colors.text : colors.muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.sm,
        BhcSpacing.edge,
        0,
      ),
      child: DecoratedBox(
        key: const ValueKey('my-files-drop-zone'),
        decoration: BoxDecoration(
          color: over ? colors.raised : null,
          borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
          border: Border.all(
            color: over ? colors.text : colors.hairline,
            width: over ? 2 : 1,
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.md,
              vertical: BhcSpacing.sm,
            ),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(Icons.move_to_inbox_outlined, color: color),
                ),
                const SizedBox(width: BhcSpacing.md),
                Expanded(
                  child: Text(
                    over
                        ? l10n.myFilesDropZoneOver
                        : l10n.myFilesDropZone(localFileCommonFormatsText()),
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: color),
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
