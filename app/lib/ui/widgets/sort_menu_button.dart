import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';

/// The one sort control of the app (ux-review T4e): a quiet "Sort: X" text
/// button with the sort icon that opens a menu of checked items. Library >
/// All and the podcast screen use it; a filter icon is only for filters.
class SortMenuButton<T> extends StatelessWidget {
  const SortMenuButton({
    super.key,
    required this.options,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.currentLabel,
  });

  final List<T> options;
  final T selected;

  /// The name of an option (current one in the button, all in the menu).
  final String Function(T option) label;
  final ValueChanged<T> onSelected;

  /// What the button shows after "Sort:" when it is not [label] of
  /// [selected] (the podcast screen's "Default" option shows the order it
  /// stands for).
  final String? currentLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = BhcColors.of(context).muted;
    return PopupMenuButton<T>(
      initialValue: selected,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final option in options)
          CheckedPopupMenuItem<T>(
            value: option,
            checked: option == selected,
            child: Text(label(option)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort, size: 18, color: muted),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                l10n.sortButton(currentLabel ?? label(selected)),
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
