import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/title_bar_inset.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The display title that opens a screen without an app bar: a back arrow when
/// the screen was pushed, then the title in the display font at 30.
///
/// Optional parts: [date] (a small localized date line, end-aligned on the
/// title's baseline), [subtitle] (a muted line under the title) and [actions]
/// (trailing widgets, end of the row).
///
/// Above the shell on macOS (see `TitleBarInset`) the title row is the title
/// bar: the window's top [titleBarHeight] dp, back arrow and title after
/// [titleBarLeadingInset], actions at the end, centred with the traffic
/// lights, and its empty area moves the window; the subtitle goes under it.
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
    if (TitleBarScope.inRowOf(context) && date == null) {
      return _inTitleBar(context, titleText);
    }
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

  Widget _inTitleBar(BuildContext context, Widget titleText) {
    final canPop = Navigator.of(context).canPop();
    final subtitleText = subtitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: titleBarHeight,
          child: Stack(
            children: [
              const Positioned.fill(child: TitleBarDragStrip()),
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: titleBarLeadingInset,
                    end: actions.isEmpty ? BhcSpacing.edge : BhcSpacing.sm,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (canPop) const BackButton(),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: canPop ? 0 : BhcSpacing.sm,
                          ),
                          // Not a hit target: the empty bar drags the window.
                          child: IgnorePointer(child: titleText),
                        ),
                      ),
                      ...actions,
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (subtitleText != null)
          Padding(
            // Under the title.
            padding: EdgeInsetsDirectional.fromSTEB(
              titleBarLeadingInset + (canPop ? 48 : BhcSpacing.sm),
              0,
              BhcSpacing.edge,
              BhcSpacing.sm,
            ),
            child: Text(
              subtitleText,
              key: subtitleKey,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          ),
      ],
    );
  }
}
