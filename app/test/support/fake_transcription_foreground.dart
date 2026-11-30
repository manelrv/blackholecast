import 'dart:async';

import 'package:blackholecast/domain/transcription_jobs.dart';

/// [TranscriptionForeground] the test drives: [set] moves the app to the foreground or
/// the background and tells the listeners.
class FakeTranscriptionForeground implements TranscriptionForeground {
  FakeTranscriptionForeground([this.foreground = true]);

  bool foreground;
  final _changes = StreamController<bool>.broadcast();

  void set(bool next) {
    foreground = next;
    _changes.add(next);
  }

  /// Changes the state without telling anyone (the abort that lands before
  /// the lifecycle event).
  void setSilently(bool next) => foreground = next;

  @override
  bool get isForeground => foreground;

  @override
  Stream<bool> get changes => _changes.stream;
}
