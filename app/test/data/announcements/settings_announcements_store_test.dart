import 'package:blackholecast/data/announcements/settings_announcements_store.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_announcements.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('keeps the list and the closed ids on the device, never synced, no '
      'schema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = SettingsAnnouncementsStore(db);
    expect(await store.readList(), isEmpty);
    expect(await store.readDismissed(), isEmpty);

    final a = announcementOf('a', kind: 'outage', link: 'https://x.example/');
    await store.writeList([a, announcementOf('b', critical: true)]);
    final end = DateTime.utc(2026, 6);
    await store.writeDismissed({'b': end, 'a': end});

    final list = await store.readList();
    expect(list.map((x) => x.id), ['a', 'b']);
    expect(list.first.kind, a.kind);
    expect(list.first.link, 'https://x.example/');
    expect(list.first.endsAt, a.endsAt);
    expect(list.last.critical, isTrue);
    expect(await store.readDismissed(), {'a': end, 'b': end});

    final rows = await db.select(db.settings).get();
    expect(rows.map((row) => row.key), [
      LocalSettings.announcementsCache,
      LocalSettings.announcementsDismissed,
    ]);
    for (final row in rows) {
      expect(SyncedSettings.syncedKeys, isNot(contains(row.key)));
    }
  });

  test('unreadable values read as empty', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: LocalSettings.announcementsCache,
            value: 'not json',
          ),
        );
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: LocalSettings.announcementsDismissed,
            value: '["a", {"id": "b"}, 7]',
          ),
        );
    final store = SettingsAnnouncementsStore(db);
    expect(await store.readList(), isEmpty);
    expect(await store.readDismissed(), isEmpty);
  });
}
