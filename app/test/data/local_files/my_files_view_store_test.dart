import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/local_files/my_files_view_store.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('the key is a device preference, never synced', () {
    expect(LocalSettings.myFilesView, 'my_files_view');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.myFilesView)));
  });

  test('nothing stored reads as the defaults', () async {
    final view = await SettingsMyFilesViewStore(db).read();
    expect(view.sort, LocalFileSort.recent);
    expect(view.group, LocalFileGroupBy.none);
    expect(view.expanded, isEmpty);
  });

  test('what is written reads back, per mode and group key', () async {
    await SettingsMyFilesViewStore(db).write(
      const MyFilesView(
        sort: LocalFileSort.duration,
        group: LocalFileGroupBy.album,
        expanded: {
          LocalFileGroupBy.album: {'Beta', ''},
          LocalFileGroupBy.status: {'played'},
        },
      ),
    );
    final view = await SettingsMyFilesViewStore(db).read();
    expect(view.sort, LocalFileSort.duration);
    expect(view.group, LocalFileGroupBy.album);
    expect(view.expanded[LocalFileGroupBy.album], {'Beta', ''});
    expect(view.expanded[LocalFileGroupBy.status], {'played'});
    final rows = await db.select(db.settings).get();
    expect(rows.single.key, 'my_files_view');
  });

  test('unreadable text and unknown names read as the defaults', () async {
    Future<MyFilesView> readText(String text) async {
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion(
              key: const Value('my_files_view'),
              value: Value(text),
            ),
          );
      return SettingsMyFilesViewStore(db).read();
    }

    expect((await readText('not json')).sort, LocalFileSort.recent);
    expect((await readText('[1]')).group, LocalFileGroupBy.none);
    final partial = await readText(
      '{"sort":"title","group":"genre","expanded":{"none":["x"],"album":["a",3]}}',
    );
    expect(partial.sort, LocalFileSort.title);
    expect(partial.group, LocalFileGroupBy.none);
    expect(partial.expanded.keys, [LocalFileGroupBy.album]);
    expect(partial.expanded[LocalFileGroupBy.album], {'a'});
  });
}
