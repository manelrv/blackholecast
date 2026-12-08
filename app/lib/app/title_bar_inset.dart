import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../ui/shell/shell_top_bar.dart'
    show shellTopBarHeight, shellTopBarLeadingInset;

/// The title-bar row's start inset (the traffic lights) and height, for bars
/// that draw in it.
const double titleBarLeadingInset = shellTopBarLeadingInset;
const double titleBarHeight = shellTopBarHeight;

/// macOS, unified title bar: the window content runs under the transparent
/// native title bar, and only the shell draws a bar there (`ShellTopBar`).
/// A route pushed above the shell covers that bar, so its own bar must be
/// the title bar: this widget (in `MaterialApp.builder`, macOS with
/// `unifiedTitleBar` only) tells every screen below it, through
/// [TitleBarScope], that the top [titleBarHeight] of the window is the
/// title-bar row. `BhcAppBar` and `ScreenHeader` then draw in that row (back
/// button and title after [titleBarLeadingInset], actions at the end,
/// centred with the traffic lights, the empty area dragging the window); a
/// screen with no bar of its own clears the row with [TitleBarScope.topOf].
/// The shell resets the scope under its own bar, so everything it shows
/// (including the screens its destinations push) is unchanged. Nothing
/// changes elsewhere.
class TitleBarInset extends ConsumerWidget {
  const TitleBarInset({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      platformServicesProvider.select((s) => s.unifiedTitleBar),
    );
    if (!active || defaultTargetPlatform != TargetPlatform.macOS) return child;
    return TitleBarScope(inRow: true, child: child);
  }
}

/// Whether the top of the window is the title-bar row for the screens below
/// (see [TitleBarInset]); false when absent.
class TitleBarScope extends InheritedWidget {
  const TitleBarScope({super.key, required this.inRow, required super.child});

  final bool inRow;

  /// The screens below put their bar in the title-bar row.
  static bool inRowOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TitleBarScope>()?.inRow ??
      false;

  /// The height a screen with no bar of its own keeps clear at the top.
  static double topOf(BuildContext context) =>
      inRowOf(context) ? titleBarHeight : 0;

  @override
  bool updateShouldNotify(TitleBarScope oldWidget) => inRow != oldWidget.inRow;
}

/// The empty area of a bar in the title-bar row: a pan moves the window and a
/// double tap zooms it (the `blackholecast/window` channel), as the shell's
/// top bar does. Put it under the bar's controls so they never start a drag.
class TitleBarDragStrip extends ConsumerWidget {
  const TitleBarDragStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = ref.read(desktopWindowProvider);
    return GestureDetector(
      key: const ValueKey('title-bar-drag'),
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => unawaited(window?.startDrag()),
      onDoubleTap: () => unawaited(window?.zoom()),
    );
  }
}
