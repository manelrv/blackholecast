import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../ui/shell/shell_top_bar.dart' show shellTopBarHeight;

/// macOS, unified title bar: the window content runs under the transparent
/// native title bar, and only the shell draws a bar there (`ShellTopBar`).
/// A route pushed above the shell covers that bar, so its `AppBar` and back
/// button would sit under the traffic lights. The top padding and view
/// padding seen by every screen grow by [shellTopBarHeight], so `SafeArea`
/// and `AppBar` clear the window controls; the shell removes the padding
/// again under its own bar (see `AppShell`). Nothing changes elsewhere.
class TitleBarInset extends ConsumerWidget {
  const TitleBarInset({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      platformServicesProvider.select((s) => s.unifiedTitleBar),
    );
    if (!active || defaultTargetPlatform != TargetPlatform.macOS) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(
          top: media.padding.top + shellTopBarHeight,
        ),
        viewPadding: media.viewPadding.copyWith(
          top: media.viewPadding.top + shellTopBarHeight,
        ),
      ),
      child: child,
    );
  }
}
