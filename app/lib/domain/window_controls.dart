/// Where the extra top inset of the system window controls comes from.
///
/// iPadOS 26 draws window controls (three dots) in the top-leading corner of a
/// windowed app and Flutter's safe area does not include them
/// (flutter/flutter#170461). The inset is in logical points and is 0 when the
/// controls take no room (full screen, iPhone, other platforms).
abstract interface class WindowControlsSource {
  /// The current extra top inset.
  Future<double> current();

  /// Calls [onInset] every time the inset changes.
  void listen(void Function(double inset) onInset);
}

/// No window controls (tests, Android, desktop, iPhone).
class NoWindowControlsSource implements WindowControlsSource {
  const NoWindowControlsSource();

  @override
  Future<double> current() async => 0;

  @override
  void listen(void Function(double inset) onInset) {}
}
