import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';

/// Keeps sync alive while the app is open (S18): creates the controller (which
/// syncs at once when signed in, so at start too, and after a sign-in) and
/// syncs again whenever the app comes back to the foreground. Other triggers
/// (a pause after a local change, a foreground refresh) live in the
/// controller and the refresh hook. Sync never blocks the UI.
class SyncAutomation extends ConsumerStatefulWidget {
  const SyncAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SyncAutomation> createState() => _SyncAutomationState();
}

class _SyncAutomationState extends ConsumerState<SyncAutomation> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    ref.read(syncControllerProvider);
    _listener = AppLifecycleListener(
      onResume: () => ref.read(syncControllerProvider).requestSync(),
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
