import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const _row = 'last_station';

void main() {
  late AppDatabase db;
  late SettingsLastStationStore store;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = SettingsLastStationStore(db);
  });
  tearDown(() => db.close());

  Future<void> put(String value) => db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion(key: const Value(_row), value: Value(value)),
      );

  Future<String?> rowValue() async => (await (db.select(
    db.settings,
  )..where((s) => s.key.equals(_row))).getSingleOrNull())?.value;

  final playedAt = DateTime.fromMillisecondsSinceEpoch(1765886400000);
  const station = RadioStation(
    id: 'curated:rac1',
    name: 'RAC1',
    streamUrl: 'https://radio.test/rac1.m3u8',
    favicon: 'https://radio.test/rac1.png',
    countryCode: 'ES',
    languages: ['catalan', 'spanish'],
    hls: true,
    curated: true,
  );

  test('a recorded clear reads as none', () async {
    await put('null');
    expect(await store.read(), isNull);
  });

  test('nothing saved reads as none', () async {
    expect(await store.read(), isNull);
  });

  test('keeps the snapshot and when it played', () async {
    await store.write(LastStation(station, playedAt));
    final read = (await store.read())!;
    expect(read.station, station);
    expect(read.playedAt, playedAt);
  });

  test('a station with only the required fields round-trips', () async {
    const bare = RadioStation(id: 'x', name: 'X', streamUrl: 'http://r.test/x');
    await store.write(LastStation(bare, playedAt));
    expect((await store.read())!.station, bare);
  });

  test('writing again replaces it; clear records that none played last '
      '(so the clear syncs), with a fresh stamp every time', () async {
    await store.write(LastStation(station, playedAt));
    const other = RadioStation(
      id: 'o',
      name: 'Other',
      streamUrl: 'https://radio.test/o',
    );
    await store.write(LastStation(other, playedAt));
    expect((await store.read())!.station, other);

    await store.clear();
    expect(await store.read(), isNull);
    expect(await rowValue(), 'null');
    final queued = await db.select(db.syncOutbox).get();
    final generation = queued.single.enqueuedAt;

    await store.clear();
    expect(await rowValue(), 'null');
    expect(
      (await db.select(db.syncOutbox).get()).single.enqueuedAt,
      greaterThan(generation),
    );
  });

  test('a clear is recorded even when nothing was ever stored', () async {
    await store.clear();
    expect(await rowValue(), 'null');
    expect((await db.select(db.syncOutbox).get()).single.itemKey, _row);
  });

  test('a write is stamped and queued like a synced setting', () async {
    await store.write(LastStation(station, playedAt));
    final outbox = await db.select(db.syncOutbox).get();
    expect(
      [for (final o in outbox) (o.kind, o.itemKey)],
      [(SyncKind.setting, _row)],
    );
    expect(
      (await db.select(db.settingStamps).get()).single.deviceId,
      await db.deviceId(),
    );
  });

  test('it is a synced key, but not one of the exported settings', () async {
    expect(SyncedSettings.syncedKeys, contains(_row));
    expect(SyncedSettings.keys, isNot(contains(_row)));
  });

  test('changes announces a write, a clear and a value that came from '
      'elsewhere', () async {
    var pings = 0;
    final sub = store.changes.listen((_) => pings++);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    final first = pings;
    await store.write(LastStation(station, playedAt));
    await pumpEventQueue();
    expect(pings, first + 1);
    await put('null');
    await pumpEventQueue();
    expect(pings, first + 2);
  });

  for (final bad in [
    'not json',
    '[]',
    '{}',
    '{"id":"a","name":"A","stream_url":"https://r.test/a","languages":[],"hls":false}',
    '{"id":"a","name":"A","stream_url":"https://r.test/a","languages":[],"hls":false,"played_at":"now"}',
    '{"id":"a","name":"A","stream_url":"file:///etc/passwd","languages":[],"hls":false,"played_at":1}',
    '{"id":"","name":"A","stream_url":"https://r.test/a","languages":[],"hls":false,"played_at":1}',
    '{"id":"a","name":"A","stream_url":"https://r.test/a","languages":[1],"hls":false,"played_at":1}',
    '{"id":"a","name":"A","stream_url":"https://r.test/a","languages":[],"hls":"yes","played_at":1}',
  ]) {
    test('a corrupt value reads as none: $bad', () async {
      await put(bad);
      expect(await store.read(), isNull);
    });
  }
}
