import 'dart:io' show Platform;

import 'package:blackholecast/app/app_info.dart' show userAgent;
import 'package:cronet_http/cronet_http.dart';
import 'package:cupertino_http/cupertino_http.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;

/// The HTTP client of the app (S2 of `odd/tasks/os-tls.md`): on iOS, iPadOS
/// and macOS URLSession (`cupertino_http`), so the encryption is Apple's and
/// not the BoringSSL bundled in dart:io. On Android, Cronet from Google Play
/// Services (`cronet_http`), so the encryption is Google's and not bundled in
/// the app; without Play Services, or when the engine cannot be built (for
/// example where JNI is unavailable), `http.Client()` (dart:io). Windows,
/// Linux and Fuchsia keep `http.Client()`.
///
/// URLSession uses an ephemeral configuration with cookies disabled and no
/// cache, and the Cronet engine has its
/// cache disabled and no storage path: no disk cache or stored credentials,
/// like the dart:io client they replace. Callers keep
/// their own timeouts, redirect policy (`followRedirects`) and headers.
///
/// The platform is the one the code really runs on (`dart:io`'s [Platform]),
/// not `defaultTargetPlatform`, which widget tests override while running on
/// the host. [platform] and the builders replace the real ones in tests.
http.Client createPlatformHttpClient({
  TargetPlatform? platform,
  http.Client Function()? apple,
  http.Client Function()? android,
  http.Client Function()? fallback,
}) {
  switch (platform ?? _hostPlatform) {
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
      return (apple ?? _appleClient)();
    case TargetPlatform.android:
      try {
        return (android ?? _androidClient)();
      } catch (_) {
        // No Play Services Cronet, or no JNI: the logging is in the builder.
        return (fallback ?? http.Client.new)();
      }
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

http.Client _appleClient() =>
    CupertinoClient.fromSessionConfiguration(appleSessionConfiguration());

/// Ephemeral (no disk cache or credential storage) with cookies explicitly
/// off: none are sent and none are accepted from a response, so nothing
/// identifies the app between requests.
@visibleForTesting
URLSessionConfiguration appleSessionConfiguration() =>
    URLSessionConfiguration.ephemeralSessionConfiguration()
      ..httpShouldSetCookies = false
      ..httpCookieAcceptPolicy =
          NSHTTPCookieAcceptPolicy.NSHTTPCookieAcceptPolicyNever
      ..cache = null;

/// The Cronet engine of this isolate, built on first use and shared by every
/// client (an engine is costly and owns the connection pools). A failure is
/// remembered, so it is logged once and not retried.
CronetEngine? _cronetEngine;
Object? _cronetFailure;

http.Client _androidClient() {
  if (_cronetFailure != null) throw _cronetFailure!;
  try {
    // The engine is shared, so a client never closes it. Cache disabled, no
    // storage path (nothing on disk). The engine's User-Agent is the app's, so
    // a request without its own header does not announce Cronet.
    if (_cronetEngine == null) {
      _cronetEngine = CronetEngine.build(
        cacheMode: CacheMode.disabled,
        userAgent: userAgent,
      );
      debugPrint('Using Cronet from Google Play Services.');
    }
  } catch (e) {
    _cronetFailure = e;
    debugPrint('Cronet from Google Play Services is unavailable.');
    rethrow;
  }
  return CronetClient.fromCronetEngine(_cronetEngine!);
}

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
