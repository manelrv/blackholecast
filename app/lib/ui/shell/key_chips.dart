import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';

/// Row height of the desktop pointer lists (the ☰ menu, the action palette
/// and the shortcuts sheet): 40 dp, a documented exception to the 44 dp touch
/// target in `design/system.md` (they are used with a pointer and a keyboard).
const double desktopRowHeight = 40;

/// The keys of a shortcut as small chips: `Ctrl` `K`.
class KeyChips extends StatelessWidget {
  const KeyChips({super.key, required this.keys});

  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: colors.muted);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < keys.length; i++)
          Padding(
            padding: EdgeInsetsDirectional.only(start: i == 0 ? 0 : 4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                  BhcShapes.of(context).small,
                ),
                border: Border.all(color: colors.hairline),
              ),
              child: Text(keys[i], style: style),
            ),
          ),
      ],
    );
  }
}
