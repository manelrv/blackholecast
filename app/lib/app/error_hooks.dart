import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/recent_errors.dart';

/// Global hooks for errors nothing else caught (T17 of
/// `odd/tasks/launch-fixes.md`, S15, S21): each one prints one line to the
/// device log (type and message: the log stays on the device) and, when a
/// [store] is given, records its type name only, never the message. No
/// service, nothing is sent anywhere.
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
  void report(String origin, Object error) {
    debugPrint(
      '$origin ${errorKind(error)}: '
      '${error.toString().replaceAll(RegExp(r'\s+'), ' ')}',
    );
    if (store != null) {
      unawaited(store.record(source: ErrorSource.app, kind: errorKind(error)));
    }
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
