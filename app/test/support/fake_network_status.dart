import 'dart:async';

import 'package:blackholecast/domain/network_status.dart';

/// In-memory [NetworkStatus]: the test moves the connection with [set]; no
/// platform channel is touched.
class FakeNetworkStatus implements NetworkStatus {
  FakeNetworkStatus([this._type = NetworkType.wifi]);

  NetworkType _type;
  final _changes = StreamController<NetworkType>.broadcast();

  NetworkType get type => _type;

  void set(NetworkType type) {
    _type = type;
    _changes.add(type);
  }

  @override
  Stream<NetworkType> watch() {
    late final StreamController<NetworkType> controller;
    StreamSubscription<NetworkType>? sub;
    controller = StreamController<NetworkType>(
      onListen: () {
        controller.add(_type);
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }
}
