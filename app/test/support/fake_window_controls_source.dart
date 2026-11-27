import 'dart:async';

import 'package:blackholecast/domain/window_controls.dart';

/// A [WindowControlsSource] with a value the test sets and pushes.
class FakeWindowControlsSource implements WindowControlsSource {
  FakeWindowControlsSource([this.inset = 0]);

  double inset;
  final _listeners = <void Function(double)>[];

  @override
  Future<double> current() async => inset;

  @override
  void listen(void Function(double inset) onInset) => _listeners.add(onInset);

  /// Changes the inset and pushes it like the native side does.
  void push(double value) {
    inset = value;
    for (final l in _listeners) {
      l(value);
    }
  }
}
