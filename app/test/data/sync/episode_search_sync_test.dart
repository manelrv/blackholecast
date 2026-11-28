import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The episode index (unified search) follows a subscription that another
/// device removed or brought back.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final feed = Uri.parse('https://a.example.com/feed');
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;
  late DateTime truth;

  setUp(() {
    truth = syncEpoch;
    server = FakeSyncServer(clock: () => truth);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  void tick() {
    const by = Duration(minutes: 1);
    truth = truth.add(by);
    a.now = a.now.add(by);
    b.now = b.now.add(by);
  }

  Future<List<String>> indexed(SyncDevice d) async => [
    for (final r
        in await d.db
            .customSelect('SELECT guid FROM episode_search ORDER BY guid')
            .get())
      r.read<String>('guid'),
  ];

  test('a remote unsubscribe empties the index, a remote resubscribe fills '
      'it again', () async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    await b.sync();
    expect(await indexed(b), ['g1', 'g2']);

    tick();
    await a.podcasts.unsubscribe(feed);
    await a.sync();
    tick();
    await b.sync();
    expect(await indexed(b), isEmpty);
    expect(await b.db.select(b.db.episodes).get(), hasLength(2));

    tick();
    await a.podcasts.subscribe(feed);
    await a.sync();
    tick();
    await b.sync();
    expect(await indexed(b), ['g1', 'g2']);
  });
}
