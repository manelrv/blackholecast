import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `episode_archive` item kind (S3): its own item, so archiving never
/// carries position or played and playing never carries archived.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  test('the full pull level is 3', () {
    expect(SyncKeys.fullPullLevel, '3');
  });

  test('a device that finished the level-2 full pull pulls everything once '
      'more and sees an archive it missed', () async {
    await a.sync();
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('2')));
    // B archives while A runs a build that ignores the kind: A's cursor
    // moves past it without storing it.
    await b.states.archive(feed, 'g1');
    await b.sync();
    await a.db.delete(a.db.episodeArchive).go();
    await a.db.delete(a.db.syncOutbox).go();

    final before = server.requests.length;
    await a.sync();

    expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
    expect((await a.states.get(feed, 'g1')).archived, isTrue);
    expect(await a.setting(SyncKeys.historyPulled), '3');
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });

  test('archive rows of a device are sent as a snapshot on account bind, '
      'unarchived ones too', () async {
    await a.states.archive(feed, 'g1');
    await a.states.archive(feed, 'g2');
    await a.states.unarchive(feed, 'g2');
    await a.db.delete(a.db.syncOutbox).go();
    await a.engine.reset();
    await a.sync();
    expect(
      server.episodeArchive('u1', feed.toString(), 'g1')!['archived'],
      isTrue,
    );
    expect(
      server.episodeArchive('u1', feed.toString(), 'g2')!['archived'],
      isFalse,
    );
    expect(await a.outbox(), isEmpty);
  });

  test('a pulled archive item is never queued', () async {
    await a.states.archive(feed, 'g1');
    await a.sync();
    await b.sync();
    expect((await b.states.get(feed, 'g1')).archived, isTrue);
    expect(await b.outbox(), isEmpty);
  });

  test('playing on another device does not unarchive', () async {
    await a.states.archive(feed, 'g1');
    await a.sync();
    await b.sync();
    b.now = b.now.add(const Duration(minutes: 1));
    await b.states.savePosition(feed, 'g1', const Duration(seconds: 30));
    await b.states.markPlayed(feed, 'g1');
    await b.sync();
    await a.sync();
    final s = await a.states.get(feed, 'g1');
    expect(s.archived, isTrue);
    expect(s.played, isTrue);
  });
}
