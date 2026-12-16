import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('the favourite stations and their ids follow the repository', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final stations = <List<String>>[];
    final ids = <Set<String>>[];
    container.listen(radioFavouritesProvider, (_, next) {
      if (next.hasValue) stations.add([for (final s in next.value!) s.id]);
    }, fireImmediately: true);
    container.listen(radioFavouriteIdsProvider, (_, next) {
      if (next.hasValue) ids.add(next.value!);
    }, fireImmediately: true);
    final repo = container.read(radioFavouritesRepositoryProvider);
    for (final id in ['a', 'b']) {
      await repo.add(
        FavouriteStation(
          id: id,
          name: id,
          streamUrl: 'https://radio.example/$id',
        ),
      );
    }
    await repo.move('b', 0);
    await repo.remove('a');
    await pumpEventQueue();
    expect(stations.last, ['b']);
    expect(ids.last, {'b'});
    expect(stations, contains(orderedEquals(['b', 'a'])));
  });
}
