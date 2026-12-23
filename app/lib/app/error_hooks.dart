import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/errors/error_kind.dart';
import '../domain/recent_errors.dart';

/// Global hooks for errors nothing else caught (T17 of
/// `odd/tasks/launch-fixes.md`, S15, S21): each one prints one line to the
/// device log (type and message; the app sends nothing, but a user can export
/// the device log, for example in a bug report) and, when a [store] is given,
/// records its kind only (`errorKind`), never the message. No service.
///
/// Both hooks call the handler that was set before them whatever the
/// telemetry does, and return its value.
///
/// - `FlutterError.onError` (framework errors: build, layout, gestures): the
///   handler that was set (by default `FlutterError.presentError`) still runs,
///   so debug builds show the error as before.
/// - `PlatformDispatcher.onError` (uncaught asynchronous errors, in every zone
///   of the isolate, which is why there is no `runZonedGuarded`): it returns
///   what the handler before it returned, `false` by default, so the engine
///   keeps its own report and crash semantics unchanged.
///
/// Pass no [store] in a background isolate: only the main isolate writes the
/// file. [dispatcher] replaces the platform one in tests.
void installErrorHooks({
  RecentErrorStore? store,
  PlatformDispatcher? dispatcher,
}) {
  // Telemetry is best effort: nothing in it may change what happens to the
  // error afterwards, so it swallows its own failures (a message that cannot
  // be described, a store that throws or rejects).
  void report(String origin, Object error) {
    try {
      String text;
      try {
        text = error.toString().replaceAll(RegExp(r'\s+'), ' ');
      } catch (_) {
        text = '(no description)';
      }
      debugPrint('$origin ${errorKind(error)}: $text');
    } catch (_) {}
    try {
      if (store != null) {
        unawaited(
          store
              .record(source: ErrorSource.app, kind: errorKind(error))
              .catchError((Object _) {}),
        );
      }
    } catch (_) {}
  }

  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    report('Uncaught Flutter error', details.exception);
    previousFlutter?.call(details);
  };

  final platform = dispatcher ?? PlatformDispatcher.instance;
  final previousPlatform = platform.onError;
  platform.onError = (error, stack) {
    report('Uncaught error', error);
    return previousPlatform?.call(error, stack) ?? false;
  };
}
