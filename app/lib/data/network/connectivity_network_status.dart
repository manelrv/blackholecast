import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../domain/network_status.dart';

/// Maps the active connections reported by `connectivity_plus` to one
/// [NetworkType]. Wi-Fi (and ethernet, also unmetered) wins over mobile; an
/// empty list or `none` is [NetworkType.none]; anything else (VPN only,
/// Bluetooth, satellite, other) is [NetworkType.other].
NetworkType networkTypeOf(List<ConnectivityResult> results) {
  if (results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet)) {
    return NetworkType.wifi;
  }
  if (results.contains(ConnectivityResult.mobile)) return NetworkType.mobile;
  if (results.isEmpty || results.every((r) => r == ConnectivityResult.none)) {
    return NetworkType.none;
  }
  return NetworkType.other;
}

/// [NetworkStatus] over `connectivity_plus`. The plugin is only touched when
/// [watch] is listened to.
class ConnectivityNetworkStatus implements NetworkStatus {
  ConnectivityNetworkStatus() : this.withSource();

  /// Uses [check] and [changes] instead of the plugin (tests).
  ConnectivityNetworkStatus.withSource({this._check, this._changes});

  final Future<List<ConnectivityResult>> Function()? _check;
  final Stream<List<ConnectivityResult>>? _changes;

  @override
  Stream<NetworkType> watch() {
    late final StreamController<NetworkType> controller;
    StreamSubscription<List<ConnectivityResult>>? sub;
    NetworkType? last;
    var changed = false;

    void emit(NetworkType type) {
      if (controller.isClosed || type == last) return;
      last = type;
      controller.add(type);
    }

    controller = StreamController<NetworkType>(
      // connectivity_plus on Linux talks to NetworkManager over the system
      // bus; without one (Flatpak) both the subscription (an async onListen
      // that rethrows) and the first check (a connect that fails in futures
      // the returned one does not own) raise errors outside what we await.
      // Running both in a guarded zone keeps them from going uncaught; the
      // type then stays unknown.
      onListen: () => runZonedGuarded(() {
        final connectivity = _check == null || _changes == null
            ? Connectivity()
            : null;
        final changes = _changes ?? connectivity!.onConnectivityChanged;
        // Listen first so a change during the first check is not lost.
        sub = changes.listen((results) {
          changed = true;
          emit(networkTypeOf(results));
        }, onError: (Object _) {});
        unawaited(
          (_check ?? connectivity!.checkConnectivity)()
              .then((results) {
                // A newer event already says more than this first answer.
                if (!changed) emit(networkTypeOf(results));
              })
              .catchError((Object _) {}),
        );
      }, (Object _, StackTrace _) {}),
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }
}
