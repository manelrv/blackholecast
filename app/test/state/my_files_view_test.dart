import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/my_files_view_store.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  ProviderContainer build() => ProviderContainer(
    overrides: [
      myFilesViewStoreProvider.overrideWithValue(SettingsMyFilesViewStore(db)),
    ],
  );

  test(
    'sort, group and open groups survive a rebuild of the providers',
    () async {
      final first = build();
      final notifier = first.read(myFilesViewProvider.notifier);
      expect(
        (await first.read(myFilesViewProvider.future)).group,
        LocalFileGroupBy.none,
      );
      await notifier.setSort(LocalFileSort.duration);
      await notifier.setGroup(LocalFileGroupBy.album);
      await notifier.setExpanded(LocalFileGroupBy.album, 'Beta', true);
      await notifier.setExpanded(LocalFileGroupBy.album, '', true);
      await notifier.setExpanded(LocalFileGroupBy.album, '', false);
      await notifier.setExpanded(LocalFileGroupBy.status, 'played', true);
      first.dispose();

      final second = build();
      addTearDown(second.dispose);
      final view = await second.read(myFilesViewProvider.future);
      expect(view.sort, LocalFileSort.duration);
      expect(view.group, LocalFileGroupBy.album);
      expect(view.expanded[LocalFileGroupBy.album], {'Beta'});
      expect(view.isExpanded(LocalFileGroupBy.status, 'played'), isTrue);
      expect(view.isExpanded(LocalFileGroupBy.artist, 'Beta'), isFalse);
    },
  );

  test('retainGroups forgets the open groups that are gone', () async {
    final c = build();
    addTearDown(c.dispose);
    await c.read(myFilesViewProvider.future);
    final notifier = c.read(myFilesViewProvider.notifier);
    await notifier.setExpanded(LocalFileGroupBy.album, 'Beta', true);
    await notifier.setExpanded(LocalFileGroupBy.album, 'Alfa', true);
    await notifier.retainGroups({
      LocalFileGroupBy.album: {'Alfa', 'Gamma'},
    });
    expect(
      c.read(myFilesViewProvider).value!.expanded[LocalFileGroupBy.album],
      {'Alfa'},
    );
    expect(
      (await SettingsMyFilesViewStore(
        db,
      ).read()).expanded[LocalFileGroupBy.album],
      {'Alfa'},
    );
  });
}
