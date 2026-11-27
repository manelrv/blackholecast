import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The display title that opens a screen without an app bar: a back arrow when
/// the screen was pushed, then the title in the display font at 30.
///
/// Optional parts: [date] (a small localized date line, end-aligned on the
/// title's baseline), [subtitle] (a muted line under the title) and [actions]
/// (trailing widgets, end of the row).
class ScreenHeader extends StatelessWidget {
  const ScreenHeader({
    super.key,
    required this.title,
    this.titleKey,
    this.date,
    this.dateKey,
    this.subtitle,
    this.subtitleKey,
    this.actions = const [],
  });

  final String title;
  final Key? titleKey;
  final DateTime? date;
  final Key? dateKey;
  final String? subtitle;
  final Key? subtitleKey;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canPop = Navigator.of(context).canPop();
    final compact = date != null || subtitle != null;
    final titleText = Semantics(
      header: true,
      child: Text(
        title,
        key: titleKey,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.displayMedium?.copyWith(fontSize: 30),
      ),
    );
    final Widget center;
    if (date != null) {
      final locale = Localizations.localeOf(context).toString();
      center = Expanded(
        // The title takes what it needs (ellipsized when long) and the date
        // keeps its own width at the end: a Flexible title next to an
        // Expanded date would split the row in halves and leave the date in
        // the middle of wide windows.
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(child: titleText),
            const SizedBox(width: BhcSpacing.md),
            Text(
              DateFormat.MMMEd(locale).format(date!).toUpperCase(),
              key: dateKey,
              maxLines: 1,
              style: theme.textTheme.labelSmall?.copyWith(
                color: BhcColors.of(context).muted,
                letterSpacing: 2,
              ),
            ),
          ],
        ),
      );
    } else if (subtitle != null) {
      center = Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            titleText,
            Text(
              subtitle!,
              key: subtitleKey,
              style: theme.textTheme.bodySmall?.copyWith(
                color: BhcColors.of(context).muted,
              ),
            ),
          ],
        ),
      );
    } else {
      center = Expanded(child: titleText);
    }
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        canPop ? BhcSpacing.sm : BhcSpacing.edge,
        BhcSpacing.md,
        actions.isEmpty ? BhcSpacing.edge : BhcSpacing.sm,
        compact ? 0 : BhcSpacing.md,
      ),
      child: Row(
        children: [if (canPop) const BackButton(), center, ...actions],
      ),
    );
  }
}
