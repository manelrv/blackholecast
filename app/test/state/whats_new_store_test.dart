import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/state/whats_new.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('the key is local only', () {
    expect(LocalSettings.whatsNewBuild, 'whats_new_build');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.whatsNewBuild)));
  });

  test('nothing stored reads as null, and nothing is written', () async {
    expect(await SettingsWhatsNewRepository(db).lastBuild(), isNull);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('the build is stored, replaced, with no outbox entry', () async {
    final repo = SettingsWhatsNewRepository(db);
    await repo.record(17);
    expect(await SettingsWhatsNewRepository(db).lastBuild(), 17);
    await repo.record(18);
    expect(await repo.lastBuild(), 18);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('a stored value that is not a number reads as null', () async {
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'whats_new_build', value: 'x'));
    expect(await SettingsWhatsNewRepository(db).lastBuild(), isNull);
  });

  test('the bundled build 17 notes exist in en, es and ca', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final notes = await loadBundledWhatsNew(rootBundle, 17);
    expect(notes, isNotNull);
    for (final lang in ['en', 'es', 'ca']) {
      expect(notes!.linesFor(lang), isNotEmpty, reason: lang);
    }
    expect(notes!.linesFor('es'), isNot(notes.linesFor('en')));
    expect(notes.linesFor('ca'), isNot(notes.linesFor('en')));
  });

  test('a build with no asset has no notes', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(await loadBundledWhatsNew(rootBundle, 9999), isNull);
  });
}
