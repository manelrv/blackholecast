import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/appearance_mode.dart';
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

  test('the key is local only', () {
    expect(LocalSettings.themeMode, 'theme_mode');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.themeMode)));
  });

  test('nothing stored: system, and nothing is written', () async {
    final repo = (await SettingsAppearanceRepository.load(db));
    expect(await repo.watch().first, AppearanceMode.system);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('round trip for every mode, stored by name, no outbox entry', () async {
    final repo = (await SettingsAppearanceRepository.load(db));
    for (final mode in AppearanceMode.values) {
      await repo.set(mode);
      expect(await repo.watch().first, mode);
      final row = await (db.select(
        db.settings,
      )..where((s) => s.key.equals('theme_mode'))).getSingle();
      expect(row.value, mode.name);
    }
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('watch emits changes', () async {
    final repo = (await SettingsAppearanceRepository.load(db));
    final seen = repo.watch().take(2).toList();
    await Future<void>.delayed(Duration.zero);
    await repo.set(AppearanceMode.dark);
    expect(await seen, [AppearanceMode.system, AppearanceMode.dark]);
  });

  test('an unknown stored value reads as system', () async {
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'theme_mode', value: 'sepia'));
    final repo = (await SettingsAppearanceRepository.load(db));
    expect(await repo.watch().first, AppearanceMode.system);
    expect(AppearanceMode.parse(null), AppearanceMode.system);
    expect(AppearanceMode.parse('light'), AppearanceMode.light);
  });
}
