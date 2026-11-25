import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('nothing stored: empty, and nothing is written', () async {
    final repo = container.read(recentSearchesRepositoryProvider);
    expect(await repo.watch().first, isEmpty);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('add keeps the order rules and survives a new container', () async {
    final repo = container.read(recentSearchesRepositoryProvider);
    for (final q in ['a', 'b', 'c', 'd', 'e', 'f', 'B']) {
      await repo.add(q);
    }
    expect(await repo.watch().first, ['B', 'f', 'e', 'd', 'c']);
    final again = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(again.dispose);
    expect(await again.read(recentSearchesRepositoryProvider).watch().first, [
      'B',
      'f',
      'e',
      'd',
      'c',
    ]);
  });

  test('a URL is not stored, even through the repository', () async {
    final repo = container.read(recentSearchesRepositoryProvider);
    await repo.add('https://example.com/feed.xml?token=abc');
    expect(await repo.watch().first, isEmpty);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('remove one, then clear all (the row is deleted)', () async {
    final repo = container.read(recentSearchesRepositoryProvider);
    await repo.add('a');
    await repo.add('b');
    await repo.remove('A');
    expect(await repo.watch().first, ['b']);
    await repo.clear();
    expect(await repo.watch().first, isEmpty);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test(
    'is kept under the local key and a broken value reads as empty',
    () async {
      final repo = container.read(recentSearchesRepositoryProvider);
      await repo.add('a');
      final rows = await db.select(db.settings).get();
      expect(rows.single.key, LocalSettings.recentSearches);
      expect(rows.single.value, '["a"]');
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(
              key: LocalSettings.recentSearches,
              value: '{nope',
            ),
          );
      expect(await repo.watch().first, isEmpty);
    },
  );
}
