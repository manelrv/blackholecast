import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';

/// "Live" with a dot: what a radio station shows where an episode shows its
/// progress (D52). [compact] is the mini player's size.
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
      color: colors.text,
      letterSpacing: compact ? 0.4 : 1.2,
      fontSize: compact ? 12 : null,
    );
    return Semantics(
      label: l10n.playerLive,
      excludeSemantics: true,
      child: Row(
        key: const ValueKey('live-badge'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 7 : 9,
            height: compact ? 7 : 9,
            decoration: BoxDecoration(
              color: colors.ring,
              shape: BoxShape.circle,
            ),
          ),
          SizedBox(width: compact ? 5 : 7),
          Text(l10n.playerLive, style: style),
        ],
      ),
    );
  }
}
