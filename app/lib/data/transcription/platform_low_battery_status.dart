import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/low_battery.dart';

/// [LowBatteryStatus] over the `blackholecast/battery` event channel of the
/// macOS Runner (`BatteryBridge.swift`). The native side sends a map when it
/// starts being listened to and on every change of the power source or of
/// Low Power Mode: `percent` (int, null without a battery), `charging` (bool)
/// and `lowPowerMode` (bool). The rule itself ([isLowBattery]) is Dart's.
/// A channel error reads as not low, and a platform with no handler never
/// reports (the queue starts as not low), so a failing reader never blocks.
class ChannelLowBatteryStatus implements LowBatteryStatus {
  ChannelLowBatteryStatus([
    EventChannel channel = const EventChannel('blackholecast/battery'),
  ]) : _channel = channel;

  final EventChannel _channel;

  @override
  Stream<bool> watch() => _channel
      .receiveBroadcastStream()
      .transform(
        StreamTransformer<Object?, bool>.fromHandlers(
          handleData: (event, sink) => sink.add(_low(event)),
          handleError: (error, stack, sink) => sink.add(false),
        ),
      )
      .distinct();

  static bool _low(Object? event) {
    if (event is! Map) return false;
    final percent = event['percent'];
    return isLowBattery(
      percent: percent is int ? percent : null,
      charging: event['charging'] == true,
      lowPowerMode: event['lowPowerMode'] == true,
    );
  }
}
