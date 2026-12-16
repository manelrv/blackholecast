import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_radio_favourites_repository.dart';
import 'package:blackholecast/data/radio/radio_api.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;

/// The car's station source built for the app (D52): the favourites of the
/// device database in the user's order, and a failed featured ask is empty.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test(
    'favourites are the stored ones, in order, as playable stations',
    () async {
      final repo = DriftRadioFavouritesRepository(db);
      await repo.add(
        const FavouriteStation(
          id: 'curated:rac1',
          name: 'RAC1',
          streamUrl: 'https://radio.example/rac1.mp3',
          favicon: 'https://radio.example/rac1.png',
        ),
      );
      await repo.add(
        const FavouriteStation(
          id: 'uuid-2',
          name: 'Flaix',
          streamUrl: 'https://radio.example/flaix.mp3',
        ),
      );
      final source = buildRadioBrowseSource(
        api: const _Configured(),
        db: db,
        client: MockClient((_) async => http.Response('', 500)),
        language: () => 'ca',
      );
      final stations = await source!.favourites();
      expect([for (final s in stations) s.id], ['curated:rac1', 'uuid-2']);
      expect(stations.first.curated, isTrue);
      expect(stations.first.streamUrl, 'https://radio.example/rac1.mp3');
    },
  );

  test('a change of favourites fires changes', () async {
    final source = buildRadioBrowseSource(
      api: const _Configured(),
      db: db,
      client: MockClient((_) async => http.Response('', 500)),
      language: () => 'en',
    );
    final fired = <void>[];
    final sub = source!.changes.listen(fired.add);
    await pumpEventQueue();
    final before = fired.length;
    await DriftRadioFavouritesRepository(db).add(
      const FavouriteStation(
        id: 'x',
        name: 'X',
        streamUrl: 'https://radio.example/x.mp3',
      ),
    );
    await pumpEventQueue();
    expect(fired.length, greaterThan(before));
    await sub.cancel();
  });

  test('featured without a server is empty, never an error', () async {
    final source = buildRadioBrowseSource(
      api: const _Configured(),
      db: db,
      client: MockClient((_) async => http.Response('', 500)),
      language: () => 'es',
    );
    expect(await source!.featured(), isEmpty);
  });

  test('without a configured radio API there is no source', () {
    expect(
      buildRadioBrowseSource(
        db: db,
        client: MockClient((_) async => http.Response('', 500)),
        language: () => 'en',
      ),
      isNull,
    );
  });
}

/// A configured catalogue whose featured ask fails.
class _Configured implements RadioApi {
  const _Configured();

  @override
  Future<List<RadioStation>> search(
    String query, {
    String? country,
    String? language,
    int limit = 20,
  }) async => const [];

  @override
  Future<List<RadioStation>> featured({
    required String country,
    String? language,
    int limit = 30,
  }) async => throw StateError('offline');

  @override
  Future<RadioStation?> station(String id) async => null;
}
