import 'dart:async';

import 'package:blackholecast/data/network/connectivity_network_status.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('networkTypeOf', () {
    test('maps connectivity_plus results to a network type', () {
      expect(networkTypeOf([ConnectivityResult.wifi]), NetworkType.wifi);
      expect(networkTypeOf([ConnectivityResult.ethernet]), NetworkType.wifi);
      expect(networkTypeOf([ConnectivityResult.mobile]), NetworkType.mobile);
      expect(networkTypeOf([ConnectivityResult.none]), NetworkType.none);
      expect(networkTypeOf(const []), NetworkType.none);
      expect(networkTypeOf([ConnectivityResult.vpn]), NetworkType.other);
      expect(networkTypeOf([ConnectivityResult.other]), NetworkType.other);
      expect(networkTypeOf([ConnectivityResult.bluetooth]), NetworkType.other);
    });

    test('Wi-Fi wins when several networks are up', () {
      expect(
        networkTypeOf([ConnectivityResult.mobile, ConnectivityResult.wifi]),
        NetworkType.wifi,
      );
      expect(
        networkTypeOf([ConnectivityResult.vpn, ConnectivityResult.mobile]),
        NetworkType.mobile,
      );
    });
  });

  group('ConnectivityNetworkStatus', () {
    test('emits the current type on listen, then distinct changes', () async {
      final changes = StreamController<List<ConnectivityResult>>.broadcast();
      final status = ConnectivityNetworkStatus.withSource(
        check: () async => [ConnectivityResult.mobile],
        changes: changes.stream,
      );
      final seen = <NetworkType>[];
      final sub = status.watch().listen(seen.add);
      await pumpEventQueue();
      changes.add([ConnectivityResult.mobile]);
      changes.add([ConnectivityResult.none]);
      changes.add([ConnectivityResult.none]);
      changes.add([ConnectivityResult.wifi, ConnectivityResult.mobile]);
      await pumpEventQueue();
      await sub.cancel();
      await changes.close();
      expect(seen, [NetworkType.mobile, NetworkType.none, NetworkType.wifi]);
    });

    test('a change that arrives before the first check is not lost', () async {
      final changes = StreamController<List<ConnectivityResult>>.broadcast();
      final check = Completer<List<ConnectivityResult>>();
      final status = ConnectivityNetworkStatus.withSource(
        check: () => check.future,
        changes: changes.stream,
      );
      final seen = <NetworkType>[];
      final sub = status.watch().listen(seen.add);
      await pumpEventQueue();
      changes.add([ConnectivityResult.wifi]);
      await pumpEventQueue();
      check.complete([ConnectivityResult.mobile]);
      await pumpEventQueue();
      await sub.cancel();
      await changes.close();
      // The newer event wins over the stale first check.
      expect(seen.last, NetworkType.wifi);
    });

    test(
      'a change stream that fails to subscribe leaks no uncaught error',
      () async {
        // connectivity_plus on Linux subscribes to NetworkManager in an async
        // onListen and rethrows there when the system bus is missing (the
        // Flatpak sandbox), outside the stream's error channel.
        late final StreamController<List<ConnectivityResult>> changes;
        changes = StreamController<List<ConnectivityResult>>.broadcast(
          onListen: () async {
            await Future<void>.delayed(Duration.zero);
            throw StateError('no system bus');
          },
        );
        final status = ConnectivityNetworkStatus.withSource(
          check: () async => [ConnectivityResult.wifi],
          changes: changes.stream,
        );
        final seen = <NetworkType>[];
        final errors = <Object>[];
        final sub = status.watch().listen(seen.add, onError: errors.add);
        await pumpEventQueue();
        await sub.cancel();
        await changes.close();
        expect(seen, [NetworkType.wifi]);
        expect(errors, isEmpty);
      },
    );

    test('a first check that fails off its own future leaks no uncaught '
        'error', () async {
      // connectivity_plus on Linux: checkConnectivity connects to
      // NetworkManager, which fails without a system bus in a future the
      // returned one does not own (seen in the Flatpak, T15 of
      // odd/tasks/v1-launch.md).
      final changes = StreamController<List<ConnectivityResult>>.broadcast();
      final status = ConnectivityNetworkStatus.withSource(
        check: () {
          unawaited(Future<void>.error(StateError('no system bus')));
          return Future.error(StateError('no system bus'));
        },
        changes: changes.stream,
      );
      final seen = <NetworkType>[];
      final errors = <Object>[];
      final sub = status.watch().listen(seen.add, onError: errors.add);
      await pumpEventQueue();
      changes.add([ConnectivityResult.mobile]);
      await pumpEventQueue();
      await sub.cancel();
      await changes.close();
      expect(seen, [NetworkType.mobile]);
      expect(errors, isEmpty);
    });
  });
}
