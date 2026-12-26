import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';

/// A state of Discover that is not the content: a `surfaceContainerLow` card
/// (hairline, `card` radius) with a title, a muted body and optional actions.
/// Never amber: it is a state, not an action.
class DiscoverCard extends StatelessWidget {
  const DiscoverCard({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        0,
      ),
      child: Container(
        padding: const EdgeInsets.all(BhcSpacing.lg),
        decoration: BhcShapes.of(context).decoration(
          BhcShapes.of(context).card,
          color: theme.colorScheme.surfaceContainerLow,
          side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: BhcSpacing.xs),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
            ),
            if (actions.isNotEmpty)
              Wrap(spacing: BhcSpacing.sm, children: actions),
          ],
        ),
      ),
    );
  }
}

/// The muted status line of Discover: [text] (with a 14 px spinner while
/// [refreshing]) and an optional quiet [retry] button at its end.
class DiscoverStatusLine extends StatelessWidget {
  const DiscoverStatusLine({
    super.key,
    required this.text,
    required this.textKey,
    this.refreshing = false,
    this.semanticsLabel,
    this.retry,
  });

  final String text;
  final Key textKey;
  final bool refreshing;

  /// What a screen reader says while [refreshing].
  final String? semanticsLabel;
  final Widget? retry;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: BhcColors.of(context).muted);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.sm,
      ),
      child: Semantics(
        liveRegion: true,
        label: refreshing ? semanticsLabel : null,
        child: Row(
          children: [
            if (refreshing) ...[
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: BhcSpacing.md),
            ],
            Expanded(
              child: Text(text, key: textKey, style: muted),
            ),
            ?retry,
          ],
        ),
      ),
    );
  }
}
