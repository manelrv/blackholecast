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
      onListen: () {
        final connectivity = _check == null || _changes == null
            ? Connectivity()
            : null;
        final changes = _changes ?? connectivity!.onConnectivityChanged;
        // Listen first so a change during the first check is not lost.
        // connectivity_plus on Linux subscribes to NetworkManager in an async
        // onListen and rethrows outside the stream when there is no system
        // bus (Flatpak); the guarded zone keeps that from going uncaught, and
        // the type then comes from the first check only.
        sub = runZonedGuarded(
          () => changes.listen((results) {
            changed = true;
            emit(networkTypeOf(results));
          }, onError: (Object _) {}),
          (Object _, StackTrace _) {},
        );
        unawaited(
          (_check ?? connectivity!.checkConnectivity)()
              .then((results) {
                // A newer event already says more than this first answer.
                if (!changed) emit(networkTypeOf(results));
              })
              .catchError((Object _) {}),
        );
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }
}
