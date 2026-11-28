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

  final a = Uri.parse('https://example.com/a.xml');
  final b = Uri.parse('https://example.com/b.xml');

  test('nothing stored: no language, nothing written', () async {
    final prefs = container.read(transcriptPreferencesProvider);
    expect(await prefs.language(a), isNull);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('a language is kept per podcast, across containers', () async {
    final prefs = container.read(transcriptPreferencesProvider);
    await prefs.setLanguage(a, 'es');
    expect(await prefs.language(a), 'es');
    expect(await prefs.language(b), isNull);
    final again = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(again.dispose);
    expect(await again.read(transcriptPreferencesProvider).language(a), 'es');
  });

  test('the feed URL is normalized; null clears; stays out of sync', () async {
    final prefs = container.read(transcriptPreferencesProvider);
    await prefs.setLanguage(Uri.parse('HTTPS://Example.com/a.xml'), 'ca');
    expect(await prefs.language(a), 'ca');
    await prefs.setLanguage(a, 'es');
    expect(await db.select(db.settings).get(), hasLength(1));
    expect(await db.select(db.syncOutbox).get(), isEmpty);
    await prefs.setLanguage(a, null);
    expect(await prefs.language(a), isNull);
    expect(await db.select(db.settings).get(), isEmpty);
    expect(
      SyncedSettings.keys.any(
        (k) => k.startsWith(LocalSettings.transcriptLanguagePrefix),
      ),
      isFalse,
    );
  });
}
