import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// Editorial rule. Single: a 1 px hairline between rows and sections.
/// [masthead]: masthead rule, two 1 px lines in the text color with a 2 px gap.
class HairlineRule extends StatelessWidget {
  const HairlineRule({super.key, this.masthead = false, this.indent = 0});

  /// Masthead rule (1 + 2 gap + 1 in the primary text color).
  final bool masthead;

  /// Horizontal inset on both sides.
  final double indent;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final line = masthead ? colors.text : colors.hairline;
    final side = BorderSide(color: line, width: BhcStroke.hairline);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: indent),
      child: ExcludeSemantics(
        child: SizedBox(
          height: masthead ? 4 : BhcStroke.hairline,
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: masthead
                  ? Border(top: side, bottom: side)
                  : Border(top: side),
            ),
          ),
        ),
      ),
    );
  }
}
