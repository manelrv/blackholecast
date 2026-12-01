import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../domain/transcription_jobs.dart';

/// [TranscriptionForeground] over Flutter's [AppLifecycleListener].
///
/// Foreground: `resumed` and `inactive`. Background: `hidden`, `paused` and
/// `detached`. `inactive` alone is a pull of Control Center or the
/// notification shade, an incoming call banner or the app switcher opening:
/// the app is still drawn and keeps GPU access, so a job does not pause for
/// it; iOS reports `hidden` (then `paused`) once the app is really not
/// visible, which is where it refuses GPU work.
class LifecycleForeground implements TranscriptionForeground {
  LifecycleForeground({AppLifecycleState? initial})
    : _foreground = _isForeground(
        initial ?? WidgetsBinding.instance.lifecycleState,
      ) {
    _listener = AppLifecycleListener(
      onStateChange: (state) {
        final next = _isForeground(state);
        if (next == _foreground) return;
        _foreground = next;
        _changes.add(next);
      },
    );
  }

  late final AppLifecycleListener _listener;
  final _changes = StreamController<bool>.broadcast();
  bool _foreground;

  /// A null state (before the first frame) counts as foreground.
  static bool _isForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  bool get isForeground => _foreground;

  @override
  Stream<bool> get changes => _changes.stream;

  void dispose() {
    _listener.dispose();
    unawaited(_changes.close());
  }
}

/// [TranscriptionForeground] for platforms that do not refuse GPU work in the
/// background (macOS, Android: CPU inference, desktop): never pauses a job.
class AlwaysForeground implements TranscriptionForeground {
  const AlwaysForeground();

  @override
  bool get isForeground => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}
