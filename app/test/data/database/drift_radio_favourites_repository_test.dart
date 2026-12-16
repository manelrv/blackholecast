import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_radio_favourites_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftRadioFavouritesRepository repo;
  late DateTime now;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 12, 16, 8);
    repo = DriftRadioFavouritesRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  FavouriteStation station(String id, [String name = 'RAC1']) =>
      FavouriteStation(
        id: id,
        name: name,
        streamUrl: 'https://radio.example/$id.mp3',
        favicon: 'https://radio.example/$id.png',
        countryCode: 'ES',
        languages: const ['ca', 'catalan'],
        hls: true,
      );

  Future<List<String>> ids() async => [
    for (final s in await repo.watchAll().first) s.id,
  ];

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<void> clearOutbox() => db.delete(db.syncOutbox).go();

  test('nothing stored: empty, nothing queued', () async {
    expect(await repo.watchAll().first, isEmpty);
    expect(await repo.watchIds().first, isEmpty);
    expect(await outbox(), isEmpty);
  });

  test(
    'add keeps the whole snapshot, goes last, is stamped and queued',
    () async {
      await repo.add(station('a'));
      await repo.add(station('b', 'Flaix'));
      final all = await repo.watchAll().first;
      expect([for (final s in all) s.id], ['a', 'b']);
      expect([for (final s in all) s.position], [0, 1]);
      expect(all[1].name, 'Flaix');
      expect(all[0].streamUrl, 'https://radio.example/a.mp3');
      expect(all[0].favicon, 'https://radio.example/a.png');
      expect(all[0].countryCode, 'ES');
      expect(all[0].languages, ['ca', 'catalan']);
      expect(all[0].hls, isTrue);
      expect(await repo.watchIds().first, {'a', 'b'});
      expect(await outbox(), {
        (SyncKind.radioFavourite, 'a'),
        (SyncKind.radioFavourite, 'b'),
      });
      final row = await (db.select(
        db.radioFavourites,
      )..where((r) => r.stationId.equals('a'))).getSingle();
      expect(row.deviceId, await db.deviceId());
      final late = row.updatedAt.difference(now).inMilliseconds;
      expect(late >= 0 && late < 100, isTrue);
      expect(row.removed, isFalse);
    },
  );

  test(
    'a station without logo, country or languages is stored as unknown',
    () async {
      await repo.add(
        const FavouriteStation(
          id: 'curated:x',
          name: 'X',
          streamUrl: 'http://radio.example/x',
        ),
      );
      final s = (await repo.watchAll().first).single;
      expect(s.favicon, isNull);
      expect(s.countryCode, isNull);
      expect(s.languages, isEmpty);
      expect(s.hls, isFalse);
    },
  );

  test('adding a favourite twice changes nothing and queues nothing', () async {
    await repo.add(station('a'));
    await clearOutbox();
    final before = await db.select(db.radioFavourites).get();
    now = now.add(const Duration(minutes: 5));
    await repo.add(station('a', 'Renamed'));
    expect(await db.select(db.radioFavourites).get(), before);
    expect(await outbox(), isEmpty);
  });

  test('remove leaves a tombstone, queued; the list and ids drop it', () async {
    await repo.add(station('a'));
    await repo.add(station('b'));
    await clearOutbox();
    now = now.add(const Duration(minutes: 1));
    await repo.remove('a');
    expect(await ids(), ['b']);
    expect(await repo.watchIds().first, {'b'});
    final row = await (db.select(
      db.radioFavourites,
    )..where((r) => r.stationId.equals('a'))).getSingle();
    expect(row.removed, isTrue);
    expect(row.name, 'RAC1', reason: 'the snapshot stays in the tombstone');
    expect(await outbox(), {(SyncKind.radioFavourite, 'a')});
    // Removing again, or an unknown one, does nothing.
    await clearOutbox();
    await repo.remove('a');
    await repo.remove('zzz');
    expect(await outbox(), isEmpty);
  });

  test('a removed favourite comes back last with the new snapshot', () async {
    await repo.add(station('a'));
    await repo.add(station('b'));
    await repo.remove('a');
    now = now.add(const Duration(minutes: 1));
    await repo.add(station('a', 'New name'));
    final all = await repo.watchAll().first;
    expect([for (final s in all) s.id], ['b', 'a']);
    expect(all[1].name, 'New name');
    expect(all[1].position, greaterThan(all[0].position));
    expect(await db.select(db.radioFavourites).get(), hasLength(2));
  });

  test('move reorders and renumbers only what changes, queued', () async {
    for (final id in ['a', 'b', 'c', 'd']) {
      await repo.add(station(id));
    }
    await clearOutbox();
    now = now.add(const Duration(minutes: 1));
    await repo.move('d', 1);
    expect(await ids(), ['a', 'd', 'b', 'c']);
    expect(
      [for (final s in await repo.watchAll().first) s.position],
      [0, 1, 2, 3],
    );
    expect(await outbox(), {
      (SyncKind.radioFavourite, 'd'),
      (SyncKind.radioFavourite, 'b'),
      (SyncKind.radioFavourite, 'c'),
    });
    await clearOutbox();
    await repo.move('a', 99); // clamped to the end
    expect(await ids(), ['d', 'b', 'c', 'a']);
    await clearOutbox();
    await repo.move('a', 3); // already there
    await repo.move('nope', 0);
    expect(await ids(), ['d', 'b', 'c', 'a']);
    expect(await outbox(), isEmpty);
    await repo.move('a', -5); // clamped to the start
    expect(await ids(), ['a', 'd', 'b', 'c']);
  });

  test(
    'move ignores tombstones and works over gaps left by removals',
    () async {
      for (final id in ['a', 'b', 'c']) {
        await repo.add(station(id));
      }
      await repo.remove('b');
      await repo.move('c', 0);
      expect(await ids(), ['c', 'a']);
      await repo.add(station('e'));
      expect(await ids(), ['c', 'a', 'e']);
    },
  );

  test('every move and removal is stamped after the row it changes', () async {
    await repo.add(station('a'));
    final first = (await db.select(db.radioFavourites).get()).single.updatedAt;
    // A clock that went back: the new stamp still sorts after the old one.
    now = now.subtract(const Duration(hours: 1));
    await repo.remove('a');
    final second = (await db.select(db.radioFavourites).get()).single.updatedAt;
    expect(second.isAfter(first), isTrue);
  });

  test('a station the server would refuse is not stored', () async {
    FavouriteStation with_({
      String id = 'a',
      String name = 'N',
      String url = 'https://radio.example/a',
      String? favicon,
      String? country,
      List<String> languages = const [],
    }) => FavouriteStation(
      id: id,
      name: name,
      streamUrl: url,
      favicon: favicon,
      countryCode: country,
      languages: languages,
    );
    final bad = {
      'empty id': with_(id: ''),
      'id over 128': with_(id: 'a' * 129),
      'empty name': with_(name: ''),
      'name over 200': with_(name: 'é' * 201),
      'name with control': with_(name: 'a\u0000b'),
      'ftp stream': with_(url: 'ftp://radio.example/a'),
      'stream credentials': with_(url: 'https://u:p@radio.example/a'),
      'stream with space': with_(url: 'https://radio.example/a b'),
      'javascript stream': with_(url: 'javascript:alert(1)'),
      'favicon ftp': with_(favicon: 'ftp://radio.example/a.png'),
      'country lower': with_(country: 'es'),
      'country three': with_(country: 'ESP'),
      'eleven languages': with_(languages: List.filled(11, 'ca')),
      'empty language': with_(languages: ['']),
      'language over 32': with_(languages: ['a' * 33]),
    };
    for (final MapEntry(:key, :value) in bad.entries) {
      await expectLater(
        repo.add(value),
        throwsA(isA<InvalidFavouriteException>()),
        reason: key,
      );
    }
    expect(await db.select(db.radioFavourites).get(), isEmpty);
    expect(await outbox(), isEmpty);
    // The limits themselves are valid.
    await repo.add(
      with_(
        id: 'a' * 128,
        name: 'é' * 200,
        url: 'http://radio.example/a',
        favicon: 'http://radio.example/a.png',
        country: 'ES',
        languages: List.filled(10, 'a' * 32),
      ),
    );
    expect(await repo.watchAll().first, hasLength(1));
  });

  test('watchAll emits after every change', () async {
    final emitted = <List<String>>[];
    final sub = repo.watchAll().listen(
      (l) => emitted.add([for (final s in l) s.id]),
    );
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await repo.add(station('a'));
    await pumpEventQueue();
    await repo.add(station('b'));
    await pumpEventQueue();
    await repo.remove('a');
    await pumpEventQueue();
    expect(emitted.first, isEmpty);
    expect(emitted.last, ['b']);
    expect(emitted, contains(orderedEquals(['a', 'b'])));
  });
}
