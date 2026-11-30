import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../../domain/transcription_jobs.dart';

/// How often a listener gets a fresh reading.
const thermalPollInterval = Duration(seconds: 30);

/// [ThermalMonitor] over the `blackholecast/thermal` channel (S9): iOS and
/// macOS answer `ProcessInfo.thermalState` (`AppDelegate.swift`,
/// `MainFlutterWindow.swift`), Android `PowerManager.getCurrentThermalStatus`
/// on API 29+ (`MainActivity.kt`), each as 0 nominal, 1 fair, 2 serious, 3
/// critical, or -1 when it cannot tell. Linux and Windows have no reading
/// ([ThermalLevel.unknown]). A change is found by polling while someone
/// listens (every [thermalPollInterval]): a job checks before every chunk
/// anyway, so the delay costs at most that.
class PlatformThermalMonitor implements ThermalMonitor {
  PlatformThermalMonitor({
    TargetPlatform? platform,
    this.pollInterval = thermalPollInterval,
  }) : _platform = platform ?? defaultTargetPlatform;

  static const _channel = MethodChannel('blackholecast/thermal');

  final TargetPlatform _platform;
  final Duration pollInterval;

  @override
  Future<ThermalLevel> current() async {
    switch (_platform) {
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
      case TargetPlatform.android:
        break;
      case TargetPlatform.linux:
      case TargetPlatform.windows:
      case TargetPlatform.fuchsia:
        return ThermalLevel.unknown;
    }
    try {
      return switch (await _channel.invokeMethod<int>('thermalState')) {
        0 => ThermalLevel.nominal,
        1 => ThermalLevel.fair,
        2 => ThermalLevel.serious,
        3 => ThermalLevel.critical,
        _ => ThermalLevel.unknown,
      };
    } on Object {
      return ThermalLevel.unknown;
    }
  }

  @override
  Stream<ThermalLevel> watch() {
    late final StreamController<ThermalLevel> controller;
    Timer? timer;
    var reading = false;
    Future<void> tick() async {
      if (reading) return;
      reading = true;
      final level = await current();
      reading = false;
      if (!controller.isClosed) controller.add(level);
    }

    controller = StreamController<ThermalLevel>(
      onListen: () {
        unawaited(tick());
        timer = Timer.periodic(pollInterval, (_) => unawaited(tick()));
      },
      onCancel: () {
        timer?.cancel();
        timer = null;
      },
    );
    return controller.stream;
  }
}
