import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

class RollingServer implements SyncTransport {
  RollingServer(this.server);
  final FakeSyncServer server;
  Future<void> Function()? onFirst;
  var count = 0;
  var rejected = 0;

  @override
  Future<SyncResponse> sync(String token, SyncRequest request) async {
    if (++count == 1) await onFirst!();
    if (count >= 2 &&
        (request.changes?.settings?.any((s) => s.key == 'last_station') ??
            false)) {
      rejected++;
      throw const SyncException(
        SyncFailureKind.invalidRequest,
        statusCode: 400,
      );
    }
    final result = await server.sync(token, request);
    return SyncResponse(
      cursor: result.cursor,
      serverTime: result.serverTime,
      more: result.more,
      changes: result.changes,
      capabilities: [
        'episode_sort',
        'radio_favourite',
        if (count == 1) 'last_station',
      ],
    );
  }
}

void main() {
  test(
    'observed rollback must not stop legacy changes in a later chunk',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch);
      final transport = RollingServer(server);
      final d = SyncDevice(server, transport: transport);
      final feed = Uri.parse('https://podcast.example/feed');
      await SettingsLastStationStore(d.db).clear();
      await d.radio.add(
        const FavouriteStation(
          id: 'f',
          name: 'F',
          streamUrl: 'https://radio.example/f',
        ),
      );
      transport.onFirst = () async {
        for (var i = 0; i < 500; i++) {
          await d.states.savePosition(
            feed,
            'ep$i',
            const Duration(seconds: 42),
          );
        }
        await d.settings.setSkipBack(30);
      };
      SyncFailureKind? failure;
      try {
        await d.sync();
      } on SyncException catch (e) {
        failure = e.kind;
      }
      final firstRun = (
        failure,
        transport.rejected,
        server.setting('u1', 'skip_back_seconds')?['value'],
      );
      await d.sync();
      expect(server.setting('u1', 'skip_back_seconds')?['value'], 30);
      expect(firstRun, (null, 0, 30));
    },
  );
}
