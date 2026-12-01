import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kReleaseMode;
import 'package:flutter/services.dart';

const _channel = MethodChannel('blackholecast/log');

/// Writes [line] to the device log. `debugPrint` is the whole path in debug
/// builds. In an iOS release build the lines `debugPrint` writes to stdout did
/// not show in the device syslog (L20 of
/// `odd/tasks/on-device-transcription.md`), so there the line also goes to the
/// `blackholecast/log` channel, which `AppDelegate.swift` writes with `os_log`
/// as a public string (`%{public}@`, otherwise the unified log redacts it).
/// Never throws.
void deviceLog(
  String line, {
  TargetPlatform? platform,
  bool release = kReleaseMode,
}) {
  debugPrint(line);
  if (!release || (platform ?? defaultTargetPlatform) != TargetPlatform.iOS) {
    return;
  }
  unawaited(
    _channel.invokeMethod<void>('log', line).then((_) {}, onError: (_) {}),
  );
}
