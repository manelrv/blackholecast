import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/library_view.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  test('the keys are local only', () {
    expect(LocalSettings.libraryView, 'library_view');
    expect(LocalSettings.librarySort, 'library_sort');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.libraryView)));
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.librarySort)));
  });

  test(
    'nothing stored: no view choice and latest episode, nothing written',
    () async {
      final repo = await SettingsLibraryPreferences.load(db);
      expect(await repo.watch().first, const LibraryPreferences());
      expect((await repo.watch().first).view, isNull);
      expect(await db.select(db.settings).get(), isEmpty);
    },
  );

  test('view and sort round trip, stored by name, no outbox entry', () async {
    final repo = await SettingsLibraryPreferences.load(db);
    await repo.setView(LibraryView.all);
    await repo.setSort(PodcastSort.mostListened);
    expect(
      await repo.watch().first,
      const LibraryPreferences(
        view: LibraryView.all,
        sort: PodcastSort.mostListened,
      ),
    );
    // A new run reads what was stored.
    expect(
      await (await SettingsLibraryPreferences.load(db)).watch().first,
      const LibraryPreferences(
        view: LibraryView.all,
        sort: PodcastSort.mostListened,
      ),
    );
    final rows = {
      for (final r in await db.select(db.settings).get()) r.key: r.value,
    };
    expect(rows, {'library_view': 'all', 'library_sort': 'mostListened'});
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('unknown stored values read as the defaults', () async {
    await (await SettingsLibraryPreferences.load(db)).setView(LibraryView.all);
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: LocalSettings.librarySort,
            value: 'bogus',
          ),
        );
    expect(
      await (await SettingsLibraryPreferences.load(db)).watch().first,
      const LibraryPreferences(view: LibraryView.all),
    );
  });
}
