import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';

/// Saves the listening position and the counted listening statistics when the app leaves the foreground
/// (`paused`, `hidden`, `detached`), so a kill in the background loses
/// nothing. Does nothing when no playback was ever started.
class LifecycleFlush extends ConsumerStatefulWidget {
  const LifecycleFlush({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LifecycleFlush> createState() => _LifecycleFlushState();
}

class _LifecycleFlushState extends ConsumerState<LifecycleFlush> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onPause: _flush,
      onHide: _flush,
      onDetach: _flush,
    );
  }

  void _flush() {
    // No tracker yet means nothing has played: nothing to save.
    if (ref.read(listeningProgressProvider.exists)) {
      ref.read(listeningProgressProvider).flush();
    }
    // Counted listening time waits in memory for up to 30 s: write it now.
    if (ref.read(listeningStatsAccumulatorProvider.exists)) {
      unawaited(ref.read(listeningStatsAccumulatorProvider).flush());
    }
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
