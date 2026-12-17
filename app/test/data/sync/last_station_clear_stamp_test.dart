import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  test(
    'a new episode beats an unseen older station even after a prior clear',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch);
      final a = SyncDevice(server);
      final b = SyncDevice(server);
      final aStore = SettingsLastStationStore(a.db, clock: () => a.now);
      final bStore = SettingsLastStationStore(b.db, clock: () => b.now);
      await bStore.clear();
      await b.sync();
      a.now = syncEpoch.add(const Duration(seconds: 1));
      await aStore.write(
        LastStation(
          const RadioStation(
            id: 'kexp',
            name: 'KEXP',
            streamUrl: 'https://radio.example/live',
          ),
          a.now,
        ),
      );
      await a.sync();
      b.now = syncEpoch.add(const Duration(seconds: 2));
      await bStore.clear();
      await b.sync();
      await a.sync();
      expect((await aStore.read(), await bStore.read()), (null, null));
    },
  );
}
