import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

/// Two things about the device's storage the model download needs.
abstract interface class DeviceStorage {
  /// Bytes available for the app at [path], or null when unknown (the caller
  /// then does not block on space).
  Future<int?> freeSpace(String path);

  /// Keeps [path] (a file or a directory) out of iCloud and device backups.
  /// iOS only; other platforms rely on their own rules (Android: the backup
  /// rules XML) and do nothing here. Never throws.
  Future<void> excludeFromBackup(String path);
}

/// [DeviceStorage] over the `blackholecast/storage` channel (iOS:
/// `AppDelegate.swift`, Android: `MainActivity.kt`) and `df` on macOS and
/// Linux. Windows reports unknown.
class PlatformDeviceStorage implements DeviceStorage {
  PlatformDeviceStorage({
    TargetPlatform? platform,
    Future<ProcessResult> Function(String, List<String>)? run,
  }) : _platform = platform ?? defaultTargetPlatform,
       _run = run ?? Process.run;

  static const _channel = MethodChannel('blackholecast/storage');

  final TargetPlatform _platform;
  final Future<ProcessResult> Function(String, List<String>) _run;

  @override
  Future<int?> freeSpace(String path) async {
    try {
      switch (_platform) {
        case TargetPlatform.iOS:
        case TargetPlatform.android:
          return await _channel.invokeMethod<int>('freeSpace', path);
        case TargetPlatform.macOS:
        case TargetPlatform.linux:
          return await _df(path);
        case TargetPlatform.windows:
        case TargetPlatform.fuchsia:
          return null;
      }
    } on Object {
      return null;
    }
  }

  Future<int?> _df(String path) async {
    final result = await _run('df', ['-k', path]);
    if (result.exitCode != 0) return null;
    final lines = (result.stdout as String).trim().split('\n');
    if (lines.length < 2) return null;
    // Filesystem 1024-blocks Used Available Capacity ... (the filesystem name
    // can hold spaces, so the columns are counted from the percent sign).
    final columns = lines.last.trim().split(RegExp(r'\s+'));
    final percent = columns.indexWhere((c) => c.endsWith('%'));
    if (percent < 1) return null;
    final kib = int.tryParse(columns[percent - 1]);
    return kib == null ? null : kib * 1024;
  }

  @override
  Future<void> excludeFromBackup(String path) async {
    if (_platform != TargetPlatform.iOS) return;
    try {
      await _channel.invokeMethod<void>('excludeFromBackup', path);
    } on Object {
      // No plugin (a test host): nothing to exclude.
    }
  }
}
