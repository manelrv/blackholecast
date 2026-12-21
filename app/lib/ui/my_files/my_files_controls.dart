import 'package:material_ui/material_ui.dart';

import '../../domain/my_files_view.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';

String myFilesSortName(AppLocalizations l10n, LocalFileSort sort) =>
    switch (sort) {
      LocalFileSort.recent => l10n.myFilesSortRecent,
      LocalFileSort.title => l10n.myFilesSortTitle,
      LocalFileSort.duration => l10n.myFilesSortDuration,
      LocalFileSort.inProgress => l10n.myFilesSortInProgress,
    };

String myFilesGroupName(AppLocalizations l10n, LocalFileGroupBy group) =>
    switch (group) {
      LocalFileGroupBy.none => l10n.myFilesGroupNone,
      LocalFileGroupBy.album => l10n.myFilesGroupAlbum,
      LocalFileGroupBy.artist => l10n.myFilesGroupArtist,
      LocalFileGroupBy.status => l10n.myFilesGroupStatus,
    };

/// "Sort by" and "Group by" side by side (S10): each shows its label and the
/// current choice and opens a menu of the options. A choice other than the
/// default is outlined.
class MyFilesControls extends StatelessWidget {
  const MyFilesControls({
    super.key,
    required this.view,
    required this.onSort,
    required this.onGroup,
  });

  final MyFilesView view;
  final ValueChanged<LocalFileSort> onSort;
  final ValueChanged<LocalFileGroupBy> onGroup;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        BhcSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: _Control<LocalFileSort>(
              key: const ValueKey('my-files-sort'),
              label: l10n.myFilesSortLabel,
              options: LocalFileSort.values,
              selected: view.sort,
              name: (o) => myFilesSortName(l10n, o),
              changed: view.sort != LocalFileSort.recent,
              onSelected: onSort,
            ),
          ),
          const SizedBox(width: BhcSpacing.sm),
          Expanded(
            child: _Control<LocalFileGroupBy>(
              key: const ValueKey('my-files-group'),
              label: l10n.myFilesGroupLabel,
              options: LocalFileGroupBy.values,
              selected: view.group,
              name: (o) => myFilesGroupName(l10n, o),
              changed: view.group != LocalFileGroupBy.none,
              onSelected: onGroup,
            ),
          ),
        ],
      ),
    );
  }
}

class _Control<T> extends StatelessWidget {
  const _Control({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.name,
    required this.changed,
    required this.onSelected,
  });

  final String label;
  final List<T> options;
  final T selected;
  final String Function(T option) name;
  final bool changed;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return PopupMenuButton<T>(
      initialValue: selected,
      tooltip: label,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final option in options)
          CheckedPopupMenuItem<T>(
            value: option,
            checked: option == selected,
            child: Text(name(option)),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 8, 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
          border: Border.all(color: changed ? colors.text : colors.hairline),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                  Text(
                    name(selected),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  ),
                ],
              ),
            ),
            Icon(Icons.expand_more, size: 18, color: colors.muted),
          ],
        ),
      ),
    );
  }
}
