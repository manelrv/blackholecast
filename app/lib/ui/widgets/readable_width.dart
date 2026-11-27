import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The widest a text or detail screen gets, in dp. Wider windows centre the
/// content and leave the rest empty (design/system.md, readable width).
const double readableMaxWidth = 720;

/// Side insets that centre content of at most [readableMaxWidth] in [width].
EdgeInsets readableInset(double width) => EdgeInsets.symmetric(
  horizontal: math.max(0, (width - readableMaxWidth) / 2),
);

/// Centres [child] and caps its width at [readableMaxWidth]. For parts outside
/// a scroll view (a pinned header); inside one, use [ReadableInset].
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: readableMaxWidth),
      child: child,
    ),
  );
}

/// Gives [builder] the side insets that cap content at [readableMaxWidth]:
/// add them to a scroll view's padding so the content is capped while the
/// scroll area (wheel, drag, scrollbar) keeps the full width.
class ReadableInset extends StatelessWidget {
  const ReadableInset({super.key, required this.builder});

  final Widget Function(BuildContext context, EdgeInsets inset) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        builder(context, readableInset(constraints.maxWidth)),
  );
}
