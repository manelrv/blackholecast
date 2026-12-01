import 'dart:async';

import 'package:blackholecast/domain/transcription_jobs.dart';

/// [ThermalMonitor] the test drives: [set] changes the level and tells the
/// listeners; [current] and [watch] are recorded.
class FakeThermalMonitor implements ThermalMonitor {
  FakeThermalMonitor([this.level = ThermalLevel.nominal]);

  ThermalLevel level;
  final _changes = StreamController<ThermalLevel>.broadcast();
  var currentCalls = 0;

  /// Runs after [current] read the level (and before it answers), with the
  /// number of the call: lets a test change things at an exact moment.
  void Function(int call)? onCurrent;

  /// Moves to [next] and emits it.
  void set(ThermalLevel next) {
    level = next;
    _changes.add(next);
  }

  /// Changes the level without telling anyone (what a poll would find).
  void setSilently(ThermalLevel next) => level = next;

  @override
  Future<ThermalLevel> current() async {
    currentCalls++;
    final read = level;
    onCurrent?.call(currentCalls);
    return read;
  }

  @override
  Stream<ThermalLevel> watch() => _changes.stream;
}
