import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';

/// Moves everything below the system window controls (iPadOS 26, windowed
/// app): the top padding and view padding seen by every screen grow by
/// [windowControlsInsetProvider], so `SafeArea`, `AppBar` and the screen
/// headers clear the controls. Nothing changes while the inset is 0.
///
/// Remove it when Flutter includes the controls in the safe area
/// (flutter/flutter#170461).
class WindowControlsInset extends ConsumerWidget {
  const WindowControlsInset({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inset = ref.watch(windowControlsInsetProvider);
    if (inset <= 0) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(top: media.padding.top + inset),
        viewPadding: media.viewPadding.copyWith(
          top: media.viewPadding.top + inset,
        ),
      ),
      child: child,
    );
  }
}
