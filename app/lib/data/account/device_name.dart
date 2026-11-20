import 'dart:io';

/// What the server lists as this device's session. Flutter and `dart:io` give
/// no model name without a plugin (and the iOS user-assigned name is not
/// available without one either), so this is the platform's generic name.
String defaultDeviceName() {
  if (Platform.isIOS) return 'iPhone';
  if (Platform.isAndroid) return 'Android';
  return Platform.operatingSystem;
}
