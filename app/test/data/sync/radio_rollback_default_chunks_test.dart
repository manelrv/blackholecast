import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  test(
    'stops sending later favourite chunks after learning of rollback',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch);
      final device = SyncDevice(server);
      final engine = SyncEngine(
        db: device.db,
        transport: server,
        credentials: () async => (
          accessToken: FakeSyncServer.tokenFor('u1'),
          userId: 'u1',
          generation: 0,
        ),
        commit: <T>(int generation, Future<T> Function() body) => body(),
        clock: () => syncEpoch,
      );
      final ids = [for (var index = 0; index < 501; index++) 'curated:s$index'];
      for (final id in ids) {
        await device.radio.add(
          FavouriteStation(
            id: id,
            name: id,
            streamUrl: 'https://radio.example/live',
          ),
        );
      }
      var requests = 0;
      server.onRequest = (_) async {
        if (++requests == 2) server.supportsRadioFavourite = false;
      };
      await engine.run();
      expect(await device.outbox(), {
        for (final id in ids) (SyncKind.radioFavourite, id),
      });
      final sentDuringRollback = server.unsupportedRadioReceived;
      server.onRequest = null;
      server.supportsRadioFavourite = true;
      await engine.run();
      expect(await device.outbox(), isEmpty);
      for (final id in ids) {
        expect(server.radioFavourite('u1', id), isNotNull);
      }
      expect(
        sentDuringRollback,
        500,
        reason: 'only the first request can race rollback',
      );
    },
  );

  test('small chunks: later favourite chunk waits after rollback', () async {
    final server = FakeSyncServer(clock: () => syncEpoch);
    final device = SyncDevice(server);
    final engine = SyncEngine(
      db: device.db,
      transport: server,
      credentials: () async => (
        accessToken: FakeSyncServer.tokenFor('u1'),
        userId: 'u1',
        generation: 0,
      ),
      commit: <T>(int generation, Future<T> Function() body) => body(),
      clock: () => syncEpoch,
      maxItemsPerRequest: 1,
    );
    for (final id in ['curated:a', 'curated:b']) {
      await device.radio.add(
        FavouriteStation(
          id: id,
          name: id,
          streamUrl: 'https://radio.example/live',
        ),
      );
    }
    var requests = 0;
    server.onRequest = (_) async {
      if (++requests == 2) server.supportsRadioFavourite = false;
    };
    await engine.run();
    expect(await device.outbox(), {
      (SyncKind.radioFavourite, 'curated:a'),
      (SyncKind.radioFavourite, 'curated:b'),
    });
    final sentDuringRollback = server.unsupportedRadioReceived;
    server.onRequest = null;
    server.supportsRadioFavourite = true;
    await engine.run();
    expect(await device.outbox(), isEmpty);
    expect(server.radioFavourite('u1', 'curated:a'), isNotNull);
    expect(server.radioFavourite('u1', 'curated:b'), isNotNull);
    expect(
      sentDuringRollback,
      1,
      reason: 'only the first request can race rollback',
    );
  });
}
