// Stresses the worker completion protocol of runInWorker with trivial jobs
// (no native code): sequential, concurrent, and with the caller isolate busy.
//
//   dart run tool/worker_stress.dart [count] [busyMs]
import 'dart:io';

import 'package:whisper_engine/src/native_backend.dart';

int _job(int x, WorkerPost post) => x + 1;

Future<void> main(List<String> args) async {
  final n = int.tryParse(args.isNotEmpty ? args[0] : '') ?? 2000;
  final busy = int.tryParse(args.length > 1 ? args[1] : '') ?? 0;
  var failures = 0;
  final errors = <String>{};
  Future<void> one(int i) async {
    try {
      final r = await runInWorker<int, int>(_job, i);
      if (r != i + 1) throw StateError('bad result $r');
    } catch (e) {
      failures++;
      errors.add('$e');
    }
  }

  for (var i = 0; i < n; i++) {
    await one(i);
  }
  stdout.writeln('sequential: $failures/$n failed');
  for (var round = 0; round < 20; round++) {
    await Future.wait([for (var i = 0; i < 50; i++) one(i)]);
  }
  stdout.writeln('concurrent: $failures failed in total');
  if (busy > 0) {
    for (var i = 0; i < 200; i++) {
      final f = one(i);
      final sw = Stopwatch()..start();
      while (sw.elapsedMilliseconds < busy) {}
      await f;
    }
    stdout.writeln('caller busy ${busy}ms: $failures failed in total');
  }
  for (final e in errors) {
    stdout.writeln('ERROR: $e');
  }
  exit(failures == 0 ? 0 : 1);
}
