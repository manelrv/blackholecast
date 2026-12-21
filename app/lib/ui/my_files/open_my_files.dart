import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/my_files.dart';
import '../shell/shell_open.dart';
import 'my_files_screen.dart';

/// Shows My files for something that arrived on its own (a file dropped on
/// the window, shared to the app, opened with it): the one way these open it,
/// as a route of the Library tab (the tabs and the mini player stay), once
/// however many files arrive and never when it is already on screen, so one
/// Back leaves it. [keepOverlays] leaves a dialog that is open where it is:
/// the screen goes on the Library underneath it.
void openMyFilesOnce(WidgetRef ref, {bool keepOverlays = false}) {
  final presence = ref.read(myFilesPresenceProvider);
  if (presence.opening || presence.visible) return;
  presence.opening = true;
  ref
      .read(shellOpenProvider.notifier)
      .open(
        ShellOpenTab.library,
        (_) => const MyFilesScreen(),
        keepOverlays: keepOverlays,
      );
  // The push happens after this frame and the screen reports itself on screen
  // after the next one.
  SchedulerBinding.instance.addPostFrameCallback((_) {
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => presence.opening = false,
    );
    SchedulerBinding.instance.ensureVisualUpdate();
  });
  SchedulerBinding.instance.ensureVisualUpdate();
}
