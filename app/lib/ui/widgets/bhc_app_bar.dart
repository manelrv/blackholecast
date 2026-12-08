import 'package:material_ui/material_ui.dart';

import '../../app/title_bar_inset.dart';

/// The app bar of every screen. Normally a plain `AppBar`.
///
/// Above the shell on macOS (see `TitleBarInset`) it is the title bar: the
/// bar is the window's top [titleBarHeight] dp row, centred with the traffic
/// lights, its content starts after [titleBarLeadingInset], and its empty
/// area (right of the traffic lights) moves the window ([TitleBarDragStrip]). [transparent] draws no
/// background there, so a screen that extends its body behind the bar (the
/// full player's glow) shows through.
class BhcAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BhcAppBar({
    super.key,
    this.title,
    this.leading,
    this.leadingWidth,
    this.centerTitle,
    this.actions,
    this.automaticallyImplyLeading = true,
    this.transparent = false,
  });

  final Widget? title;
  final Widget? leading;
  final double? leadingWidth;
  final bool? centerTitle;
  final List<Widget>? actions;
  final bool automaticallyImplyLeading;
  final bool transparent;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final inRow = TitleBarScope.inRowOf(context);
    final bar = AppBar(
      title: title,
      leading: leading,
      leadingWidth: leadingWidth,
      centerTitle: centerTitle,
      actions: actions,
      automaticallyImplyLeading: automaticallyImplyLeading,
      toolbarHeight: inRow ? titleBarHeight : null,
      backgroundColor: inRow && transparent ? const Color(0x00000000) : null,
      // Behind the controls: what they leave empty moves the window.
      flexibleSpace: inRow ? const TitleBarDragStrip() : null,
    );
    if (!inRow) return bar;
    // `AppBar` keeps its content inside the left safe area: the traffic
    // lights' room.
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(
          left: media.padding.left + titleBarLeadingInset,
        ),
      ),
      child: bar,
    );
  }
}
