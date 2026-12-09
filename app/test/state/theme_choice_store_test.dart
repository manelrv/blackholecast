import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/appearance_mode.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/theme/bhc_theme_file.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('the key is local only', () {
    expect(LocalSettings.themeId, 'theme_id');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.themeId)));
  });

  test('nothing stored: standard, and nothing is written', () async {
    final repo = await SettingsThemeChoiceRepository.load(db);
    expect(await repo.watch().first, defaultThemeId);
    expect(defaultThemeId, BhcThemeFile.standard.id);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('the id round-trips, stored as is, with no outbox entry', () async {
    final repo = await SettingsThemeChoiceRepository.load(db);
    await repo.set('terminal-fosforo');
    expect(await repo.watch().first, 'terminal-fosforo');
    final row = await (db.select(
      db.settings,
    )..where((s) => s.key.equals('theme_id'))).getSingle();
    expect(row.value, 'terminal-fosforo');
    expect(await db.select(db.syncOutbox).get(), isEmpty);
    // A new load (next start) reads it back.
    final again = await SettingsThemeChoiceRepository.load(db);
    expect(await again.watch().first, 'terminal-fosforo');
  });

  test('watch emits changes', () async {
    final repo = await SettingsThemeChoiceRepository.load(db);
    final seen = repo.watch().take(2).toList();
    await Future<void>.delayed(Duration.zero);
    await repo.set('other');
    expect(await seen, [defaultThemeId, 'other']);
  });

  test('an unknown or missing id selects the standard theme', () async {
    final container = ProviderContainer(
      overrides: [
        bundledThemesProvider.overrideWith(
          (ref) async => [BhcThemeFile.standard],
        ),
        themeChoiceRepositoryProvider.overrideWithValue(
          await SettingsThemeChoiceRepository.load(db),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(selectedThemeProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(selectedThemeProvider).id, 'standard');

    await container.read(themeChoiceRepositoryProvider).set('no-such-theme');
    await pumpEventQueue();
    expect(container.read(themeChoiceProvider).value, 'no-such-theme');
    expect(container.read(selectedThemeProvider), same(BhcThemeFile.standard));
  });
}
