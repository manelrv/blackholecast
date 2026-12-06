import 'dart:io' show Platform;

import 'package:cupertino_http/cupertino_http.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;

/// The HTTP client of the app (S2 of `odd/tasks/os-tls.md`): on iOS, iPadOS
/// and macOS URLSession (`cupertino_http`), so the encryption is Apple's and
/// not the BoringSSL bundled in dart:io. Android, Windows, Linux and Fuchsia
/// keep `http.Client()` (dart:io); Android is a follow-up.
///
/// URLSession uses an ephemeral configuration: no disk cache, cookies or
/// stored credentials, like the dart:io client it replaces. Callers keep
/// their own timeouts, redirect policy (`followRedirects`) and headers.
///
/// The platform is the one the code really runs on (`dart:io`'s [Platform]),
/// not `defaultTargetPlatform`, which widget tests override while running on
/// the host. [platform] and the builders replace the real ones in tests.
http.Client createPlatformHttpClient({
  TargetPlatform? platform,
  http.Client Function()? apple,
  http.Client Function()? fallback,
}) {
  switch (platform ?? _hostPlatform) {
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
      return (apple ?? _appleClient)();
    case TargetPlatform.android:
    case TargetPlatform.windows:
    case TargetPlatform.linux:
    case TargetPlatform.fuchsia:
      return (fallback ?? http.Client.new)();
  }
}

/// Closes [client] without throwing: `CupertinoClient.close` throws a
/// [StateError] while requests are running, and a shared client is closed
/// at teardown, when some may be.
void closeQuietly(http.Client client) {
  try {
    client.close();
  } catch (e) {
    debugPrint('Closing the HTTP client failed (${e.runtimeType}).');
  }
}

http.Client _appleClient() => CupertinoClient.fromSessionConfiguration(
  URLSessionConfiguration.ephemeralSessionConfiguration(),
);

/// Whether just_audio sends request headers (the User-Agent) through its
/// localhost proxy, which fetches with dart:io's HttpClient. False where the
/// native player (AVPlayer, ExoPlayer) sends them itself, so playback also
/// goes through the OS network stack (S2); Windows and Linux keep the proxy.
bool useAudioProxyForHeaders({TargetPlatform? platform}) => switch (platform ??
    _hostPlatform) {
  TargetPlatform.iOS || TargetPlatform.macOS || TargetPlatform.android => false,
  _ => true,
};

/// Tests set this to [TargetPlatform.linux] (`test/flutter_test_config.dart`):
/// they run on a host with neither JNI nor a reason to open URLSession, and
/// keep the dart:io client they always used.
@visibleForTesting
TargetPlatform? debugHostPlatform;

TargetPlatform get _hostPlatform => debugHostPlatform ?? _realPlatform;

TargetPlatform get _realPlatform => Platform.isIOS
    ? TargetPlatform.iOS
    : Platform.isMacOS
    ? TargetPlatform.macOS
    : Platform.isAndroid
    ? TargetPlatform.android
    : Platform.isWindows
    ? TargetPlatform.windows
    : TargetPlatform.linux;
