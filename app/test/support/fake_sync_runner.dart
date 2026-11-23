import 'dart:async';

import 'package:blackholecast/domain/sync.dart';

/// A [SyncRunner] for the controller and widget tests: counts runs and
/// resets, can be held and made to fail.
class FakeSyncRunner implements SyncRunner {
  int runs = 0;
  int resets = 0;
  DateTime? synced;

  /// Failures for the next runs, oldest first (one per run).
  final failures = <SyncException>[];

  /// When set, a run waits for it.
  Completer<void>? gate;

  final pending = StreamController<void>.broadcast(sync: true);

  /// Order of `run` and `reset` calls, for ordering assertions.
  final calls = <String>[];

  /// Called when a run starts.
  void Function()? onRun;

  @override
  Future<void> run() async {
    runs++;
    calls.add('run');
    onRun?.call();
    await gate?.future;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    synced = DateTime.utc(2026, 11, 20, 12, runs);
  }

  @override
  Future<void> reset() async {
    resets++;
    calls.add('reset');
    synced = null;
  }

  @override
  Stream<void> get pendingChanges => pending.stream;

  @override
  Future<DateTime?> lastSyncedAt() async => synced;

  bool partial = false;

  @override
  Future<bool> queueNotFullySynced() async => partial;
}
