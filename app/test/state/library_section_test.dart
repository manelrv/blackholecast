import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_radio.dart';

void main() {
  ProviderContainer containerWith(LibrarySectionStore store) {
    final container = ProviderContainer(
      overrides: [librarySectionStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('defaults to Podcasts', () async {
    final c = containerWith(MemoryLibrarySectionStore());
    expect(
      await c.read(librarySectionProvider.future),
      LibrarySection.podcasts,
    );
  });

  test('reads the stored section', () async {
    final c = containerWith(MemoryLibrarySectionStore('radio'));
    expect(await c.read(librarySectionProvider.future), LibrarySection.radio);
  });

  test('an unknown stored value reads as Podcasts', () async {
    final c = containerWith(MemoryLibrarySectionStore('jazz'));
    expect(
      await c.read(librarySectionProvider.future),
      LibrarySection.podcasts,
    );
  });

  test('reads the stored Historial section', () async {
    final c = containerWith(MemoryLibrarySectionStore('history'));
    expect(await c.read(librarySectionProvider.future), LibrarySection.history);
  });

  test('parse keeps the three sections and nothing else', () {
    expect(parseLibrarySection('podcasts'), LibrarySection.podcasts);
    expect(parseLibrarySection('radio'), LibrarySection.radio);
    expect(parseLibrarySection('history'), LibrarySection.history);
    expect(parseLibrarySection('History'), isNull);
    expect(parseLibrarySection('archive'), isNull);
    expect(parseLibrarySection(''), isNull);
    expect(parseLibrarySection(null), isNull);
  });

  test('choose updates the state and writes', () async {
    final store = MemoryLibrarySectionStore();
    final c = containerWith(store);
    await c.read(librarySectionProvider.future);
    await c.read(librarySectionProvider.notifier).choose(LibrarySection.radio);
    expect(c.read(librarySectionProvider).value, LibrarySection.radio);
    expect(store.writes, [LibrarySection.radio]);
    expect(store.value, 'radio');
  });

  group('settings row', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('persists across a new container on the same database', () async {
      ProviderContainer build() => ProviderContainer(
        overrides: [
          librarySectionStoreProvider.overrideWithValue(
            SettingsLibrarySectionStore(db),
          ),
        ],
      );
      final first = build();
      expect(
        await first.read(librarySectionProvider.future),
        LibrarySection.podcasts,
      );
      await first
          .read(librarySectionProvider.notifier)
          .choose(LibrarySection.radio);
      first.dispose();
      final second = build();
      addTearDown(second.dispose);
      expect(
        await second.read(librarySectionProvider.future),
        LibrarySection.radio,
      );
      final rows = await db.select(db.settings).get();
      expect(rows.single.key, 'library_section');
      expect(rows.single.value, 'radio');
    });

    test('an unknown value in the row reads as Podcasts', () async {
      await db
          .into(db.settings)
          .insert(
            SettingsCompanion(
              key: const Value('library_section'),
              value: const Value('jazz'),
            ),
          );
      expect(await SettingsLibrarySectionStore(db).read(), isNull);
    });
  });
}
