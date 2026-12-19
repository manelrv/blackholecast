import 'package:material_ui/material_ui.dart';

import '../../domain/my_files_view.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';

/// The name a group is shown with: the album or artist, "No album" / "No
/// artist" for the files that have none, or the status.
String myFilesGroupTitle(
  AppLocalizations l10n,
  LocalFileGroupBy mode,
  LocalFileGroup group,
) {
  final status = group.status;
  if (status != null) {
    return switch (status) {
      LocalFileStatus.inProgress => l10n.myFilesStatusInProgress,
      LocalFileStatus.unplayed => l10n.myFilesStatusUnplayed,
      LocalFileStatus.played => l10n.myFilesStatusPlayed,
    };
  }
  return group.name ??
      (mode == LocalFileGroupBy.album
          ? l10n.myFilesNoAlbum
          : l10n.myFilesNoArtist);
}

/// The collapsible header of a group: its name, how many files it holds and a
/// chevron. A tap opens or closes it.
class MyFilesGroupHeader extends StatelessWidget {
  const MyFilesGroupHeader({
    super.key,
    required this.title,
    required this.count,
    required this.expanded,
    required this.onToggle,
  });

  final String title;
  final int count;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Semantics(
      button: true,
      expanded: expanded,
      child: InkWell(
        onTap: onToggle,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            border: Border(top: BorderSide(color: colors.hairline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: BhcTypography.of(context).display,
                        fontSize: 15,
                        fontWeight: BhcType.medium,
                      ),
                    ),
                    Text(
                      l10n.myFilesFileCount(count),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                color: colors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
