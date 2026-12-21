import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files_auto_delete.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';
import '../widgets/format_bytes.dart';
import 'my_files_screen.dart';

/// The "My files" row of the Library (S5): how many files and the space they
/// use (or what the section is, while it is empty); opens the screen.
class MyFilesEntry extends ConsumerWidget {
  const MyFilesEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final shapes = BhcShapes.of(context);
    final locale = Localizations.localeOf(context).toString();
    final count = ref.watch(
      localFilesProvider.select((a) => a.value?.length ?? 0),
    );
    final bytes = ref.watch(localFilesBytesProvider).value ?? 0;
    // The list of "Will be deleted soon": the same review as the section.
    final soon = ref.watch(
      autoDeleteReviewProvider.select((r) => r.soon.length),
    );
    final subtitle = count == 0
        ? l10n.myFilesEntryEmpty
        : l10n.myFilesCountSize(count, formatBytes(bytes, locale));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Material(
        color: colors.raised,
        shape: shapes.border(
          shapes.mini,
          side: BorderSide(color: colors.hairline),
        ),
        child: InkWell(
          key: const ValueKey('my-files-entry'),
          customBorder: shapes.border(shapes.mini),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              settings: const RouteSettings(name: myFilesRouteName),
              builder: (_) => const MyFilesScreen(),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BhcSpacing.md,
                vertical: BhcSpacing.sm,
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(shapes.row),
                      border: Border.all(color: colors.hairline),
                    ),
                    child: const Icon(Icons.audio_file_outlined),
                  ),
                  const SizedBox(width: BhcSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.myFilesTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontFamily: BhcTypography.of(context).display,
                            fontWeight: BhcType.medium,
                          ),
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                        if (soon > 0)
                          Text(
                            l10n.myFilesEntrySoon(soon),
                            key: const ValueKey('my-files-entry-soon'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: colors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
