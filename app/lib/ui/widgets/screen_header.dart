import 'package:material_ui/material_ui.dart';

import '../theme/bhc_tokens.dart';

/// The display title that opens a screen without an app bar: a back arrow when
/// the screen was pushed, then the title in the display font at 30.
class ScreenHeader extends StatelessWidget {
  const ScreenHeader({super.key, required this.title, this.titleKey});

  final String title;
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        canPop ? BhcSpacing.sm : BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        BhcSpacing.md,
      ),
      child: Row(
        children: [
          if (canPop) const BackButton(),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                key: titleKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.displayMedium
                    ?.copyWith(fontSize: 30),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
