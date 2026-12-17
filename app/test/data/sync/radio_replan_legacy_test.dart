import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  test(
    'rollback replan drains legacy changes and retains every favourite',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch);
      final device = SyncDevice(server);
      final feed = Uri.parse('https://podcast.example/feed');
      final ids = [for (var index = 0; index < 501; index++) 'curated:s$index'];
      final radioQueue = {for (final id in ids) (SyncKind.radioFavourite, id)};
      for (final id in ids) {
        await device.radio.add(
          FavouriteStation(
            id: id,
            name: id,
            streamUrl: 'https://radio.example/live',
          ),
        );
      }
      await device.settings.setSkipBack(30);
      expect(await device.outbox(), {
        ...radioQueue,
        (SyncKind.setting, SyncedSettings.skipBack),
      });

      var calls = 0;
      server.onRequest = (_) async {
        if (++calls == 2) {
          expect(await device.outbox(), radioQueue);
          // These edits arrive while the first favourite chunk is in flight.
          await device.states.savePosition(
            feed,
            'ep1',
            const Duration(seconds: 42),
          );
          await device.settings.setAutoplayQueue(false);
          expect(await device.outbox(), {
            ...radioQueue,
            (SyncKind.episodeState, episodeStateKey('$feed', 'ep1')),
            (SyncKind.setting, SyncedSettings.autoplayQueue),
          });
          server.supportsRadioFavourite = false;
        }
        expect(
          calls,
          lessThanOrEqualTo(3),
          reason: 'rollback replan must terminate',
        );
      };
      await device.sync();
      expect(server.episodeState('u1', '$feed', 'ep1')?['position_ms'], 42000);
      expect(
        server.setting('u1', SyncedSettings.autoplayQueue)?['value'],
        false,
      );
      expect(server.setting('u1', SyncedSettings.skipBack)?['value'], 30);
      expect(server.requests.map((req) => req['cursor']), [null, '1', '1']);
      expect(await device.setting(SyncKeys.cursor), '3');
      expect(server.unsupportedRadioReceived, 500);
      expect(await device.outbox(), radioQueue);
      expect(
        ids.where((id) => server.radioFavourite('u1', id) != null),
        isEmpty,
      );

      server.onRequest = null;
      server.requests.clear();
      await device.sync();
      expect(server.requests.single['cursor'], '3');
      expect(await device.outbox(), radioQueue);
      expect(server.unsupportedRadioReceived, 500);

      server.supportsRadioFavourite = true;
      server.requests.clear();
      await device.sync();
      expect(server.requests.map((req) => req['cursor']), ['3', '3', '503']);
      expect(await device.setting(SyncKeys.cursor), '504');
      expect(await device.outbox(), isEmpty);
      expect(
        ids.where((id) => server.radioFavourite('u1', id) == null),
        isEmpty,
      );

      server.requests.clear();
      await device.sync();
      expect(server.requests.map((req) => req['cursor']), [null, '500']);
      server.requests.clear();
      await device.sync();
      expect(server.requests.single['cursor'], '504');
      expect(await device.outbox(), isEmpty);
    },
  );
}
