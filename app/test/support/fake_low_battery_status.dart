import 'dart:async';

import 'package:blackholecast/domain/low_battery.dart';

/// [LowBatteryStatus] for tests: [set] says whether the battery is low now.
class FakeLowBatteryStatus implements LowBatteryStatus {
  FakeLowBatteryStatus([this._low = false]);

  bool _low;
  final _changes = StreamController<bool>.broadcast();

  void set(bool low) {
    _low = low;
    _changes.add(low);
  }

  @override
  Stream<bool> watch() async* {
    yield _low;
    yield* _changes.stream;
  }
}
