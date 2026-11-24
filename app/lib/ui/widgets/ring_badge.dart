import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';

/// Small count badge drawn as an amber ring around the number (new episodes).
/// Draws nothing for a count of zero or less.
class RingBadge extends StatelessWidget {
  const RingBadge({super.key, required this.count, this.semanticLabel});

  final int count;

  /// Replaces the spoken count when the surrounding widget already says it.
  final String? semanticLabel;

  static const double size = 24;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final colors = BhcColors.of(context);
    final label = count > 99 ? '99+' : '$count';
    return Semantics(
      label: semanticLabel,
      child: Container(
        constraints: const BoxConstraints(minWidth: size, minHeight: size),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          shape: StadiumBorder(
            side: BorderSide(color: colors.ring, width: 1.5),
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: colors.text, height: 1, letterSpacing: 0),
        ),
      ),
    );
  }
}
