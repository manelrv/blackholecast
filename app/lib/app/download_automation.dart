import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/my_files_auto_delete.dart';
import '../state/providers.dart';
import '../ui/downloads/download_stall.dart' show downloadStallProvider;

/// Keeps the download automation alive while the app is open: deletes an
/// episode's download once it is played (S12), and looks for new episodes to
/// download automatically (S11) after the first frame and whenever the app
/// comes back to the foreground. That covers what the background refresh
/// stored while the app was closed; foreground refreshes start it themselves
/// (`FeedRefreshController`). The background worker never downloads. Also
/// saves the chapters file of every finished download (S8), and keeps the
/// stalled-download count (I28) running.
class DownloadAutomation extends ConsumerStatefulWidget {
  const DownloadAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DownloadAutomation> createState() => _DownloadAutomationState();
}

class _DownloadAutomationState extends ConsumerState<DownloadAutomation> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    ref.read(deleteAfterListeningProvider);
    ref.read(myFilesAutoDeleteProvider);
    ref.read(chapterDownloadsProvider);
    // The stall count runs from app start, not from the first screen. A
    // listener, not a read: a provider nobody listens to is paused.
    ref.listenManual(downloadStallProvider, (_, _) {});
    final foreground = ref.read(appForegroundProvider);
    final current = WidgetsBinding.instance.lifecycleState;
    foreground.value = _isForeground(current);
    _listener = AppLifecycleListener(
      onStateChange: (state) => foreground.value = _isForeground(state),
      onResume: _run,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run();
    });
  }

  /// A transitional `inactive` (dialogs, the app switcher) still counts as
  /// foreground; hidden, paused and detached do not. Unknown counts too.
  static bool _isForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  void _run() {
    // My files' automatic deletion (S9): never throws, and does nothing while
    // both settings are Never.
    unawaited(ref.read(myFilesAutoDeleteProvider).run());
    // A failure only means no automatic download this time.
    unawaited(
      ref
          .read(autoDownloaderProvider)
          .run()
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
