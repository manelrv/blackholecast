import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const _row = 'radio_last_station';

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

  test('writing again replaces it; clear removes the row', () async {
    await store.write(LastStation(station, playedAt));
    const other = RadioStation(
      id: 'o',
      name: 'Other',
      streamUrl: 'https://radio.test/o',
    );
    await store.write(LastStation(other, playedAt));
    expect((await store.read())!.station, other);
    expect(await db.select(db.settings).get(), hasLength(1));

    await store.clear();
    expect(await store.read(), isNull);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('it is a device row, never synced', () async {
    await store.write(LastStation(station, playedAt));
    expect((await db.select(db.settings).get()).single.key, _row);
    expect(SyncedSettings.keys, isNot(contains(_row)));
  });

  for (final bad in [
    'not json',
    '[]',
    '{}',
    '{"id":"a","name":"A","streamUrl":"https://r.test/a","languages":[],"hls":false}',
    '{"id":"a","name":"A","streamUrl":"https://r.test/a","languages":[],"hls":false,"playedAt":"now"}',
    '{"id":"a","name":"A","streamUrl":"file:///etc/passwd","languages":[],"hls":false,"playedAt":1}',
    '{"id":"","name":"A","streamUrl":"https://r.test/a","languages":[],"hls":false,"playedAt":1}',
    '{"id":"a","name":"A","streamUrl":"https://r.test/a","languages":[1],"hls":false,"playedAt":1}',
    '{"id":"a","name":"A","streamUrl":"https://r.test/a","languages":[],"hls":"yes","playedAt":1}',
  ]) {
    test('a corrupt value reads as none: $bad', () async {
      await put(bad);
      expect(await store.read(), isNull);
    });
  }
}
