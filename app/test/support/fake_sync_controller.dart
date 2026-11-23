import 'dart:async';

import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/state/sync_controller.dart';

/// The sync controller of widget tests: no engine, no timers. Records what
/// the app asked for and shows whatever [emit] sets.
class FakeSyncController implements SyncController {
  FakeSyncController([this._status = const SyncStatus()]);

  SyncStatus _status;
  final _controller = StreamController<SyncStatus>.broadcast();

  bool started = false;
  int requests = 0;
  int syncNows = 0;
  Completer<void>? gate;

  void emit(SyncStatus status) {
    _status = status;
    _controller.add(status);
  }

  @override
  SyncStatus get status => _status;

  @override
  Stream<SyncStatus> get statuses => _controller.stream;

  @override
  void start() => started = true;

  @override
  void requestSync() => requests++;

  @override
  Future<void> syncNow() async {
    syncNows++;
    await gate?.future;
  }

  @override
  void dispose() => unawaited(_controller.close());

  @override
  Duration get debounce => const Duration(seconds: 5);

  @override
  Duration get maxWait => const Duration(seconds: 30);

  @override
  List<Duration> get backoff => const [];
}
