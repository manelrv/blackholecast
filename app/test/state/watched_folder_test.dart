import 'dart:async';

import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/watched_folder.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/watched_folder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_local_files.dart';
import '../support/fake_watched_folder.dart';

const _tree = WatchedFolder(uri: 'content://tree/Music', name: 'Music');
final _now = DateTime.utc(2026, 12, 20, 12);
final _old = _now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch;

WatchedEntry _doc(String id, String name, {int? modified}) =>
    WatchedEntry(id: id, name: name, lastModified: modified ?? _old);

void main() {
  late FakeWatchedFolderPlatform platform;
  late MemoryWatchedFolderStore store;
  late FakeLocalFileLibrary library;

  ProviderContainer build({bool available = true}) {
    platform = FakeWatchedFolderPlatform(available: available)..picked = _tree;
    store = MemoryWatchedFolderStore();
    library = FakeLocalFileLibrary();
    final c = ProviderContainer(
      overrides: [
        watchedFolderPlatformProvider.overrideWithValue(platform),
        watchedFolderStoreProvider.overrideWithValue(store),
        watchedFolderClockProvider.overrideWithValue(() => _now),
        localFileLibraryProvider.overrideWithValue(library),
        importFolderStoreProvider.overrideWithValue(MemoryImportFolderStore()),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<WatchedFolderController> controller(ProviderContainer c) async {
    await c.read(watchedFolderProvider.future);
    return c.read(watchedFolderProvider.notifier);
  }

  group('choosing the folder', () {
    test('stores the folder and adds the audio already in it', () async {
      final c = build();
      platform.entries.addAll([
        _doc('d1', 'one.mp3'),
        _doc('d2', 'two.flac'),
        _doc('d3', 'cover.jpg'),
        _doc('d4', 'notes.txt'),
      ]);
      final result = await (await controller(c)).choose();
      expect(result.added, 2);
      expect(store.folder, _tree);
      expect(library.imported, ['one.mp3', 'two.flac']);
      expect(c.read(watchedFolderProvider).value!.folder, _tree);
      // Only audio is copied out of the folder.
      expect(platform.staged.map((s) => s.$2), ['d1', 'd2']);
    });

    test('a cancelled picker changes nothing', () async {
      final c = build();
      platform.picked = null;
      final result = await (await controller(c)).choose();
      expect(result.added, 0);
      expect(store.folder, isNull);
      expect(platform.listed, isEmpty);
    });

    test('a folder that cannot be used is reported and not stored', () async {
      final c = build();
      platform.pickError = const WatchedFolderException(
        WatchedFolderProblem.pickFailed,
      );
      final result = await (await controller(c)).choose();
      expect(result.problem, WatchedFolderProblem.pickFailed);
      expect(store.folder, isNull);
      expect(store.problem, isNull);
    });

    test('choosing another folder releases the first one', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      platform.picked = const WatchedFolder(
        uri: 'content://tree/Other',
        name: 'Other',
      );
      await controller0.choose();
      expect(platform.released, [_tree.uri]);
      expect(store.folder!.uri, 'content://tree/Other');
    });

    test('choosing the same folder again does not release it', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      await controller0.choose();
      expect(platform.released, isEmpty);
    });

    test('a new choice clears the explanation of an earlier problem', () async {
      final c = build();
      store.problem = WatchedFolderProblem.revoked;
      final controller0 = await controller(c);
      expect(
        c.read(watchedFolderProvider).value!.problem,
        WatchedFolderProblem.revoked,
      );
      await controller0.choose();
      expect(store.problem, isNull);
      expect(c.read(watchedFolderProvider).value!.problem, isNull);
    });
  });

  group('scanning', () {
    Future<WatchedFolderController> watching(ProviderContainer c) async {
      final controller0 = await controller(c);
      await controller0.choose();
      platform.staged.clear();
      library.imported.clear();
      return controller0;
    }

    test('adds only what is new, never a file twice', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      final controller0 = await watching(c);
      platform.entries.add(_doc('d2', 'two.mp3'));
      final first = await controller0.scan();
      expect(first.added, 1);
      expect(library.imported, ['two.mp3']);
      final second = await controller0.scan();
      expect(second.added, 0);
      expect(library.imported, ['two.mp3']);
    });

    test('a file deleted from My files is not imported again', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      final controller0 = await watching(c);
      await controller0.scan();
      // Imported at choose time; now the user deletes the copy.
      await library.delete('new0');
      final again = await controller0.scan();
      expect(again.added, 0);
      expect(library.imported, isEmpty);
    });

    test(
      'a file that is not audio by content is remembered, not retried',
      () async {
        final c = build();
        platform.entries.add(_doc('d1', 'fake.mp3'));
        final controller0 = await controller(c);
        library.unsupportedNames.add('fake.mp3');
        await controller0.choose();
        expect(store.ledger[_tree.uri]!.keys, contains('d1'));
        platform.staged.clear();
        await controller0.scan();
        expect(platform.staged, isEmpty);
      },
    );

    test('a file that could not be read is tried again next time', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      platform.stageFails.add('d1');
      final controller0 = await controller(c);
      final first = await controller0.choose();
      expect(first.added, 0);
      expect(store.ledger[_tree.uri] ?? {}, isEmpty);
      platform.stageFails.clear();
      final second = await controller0.scan();
      expect(second.added, 1);
    });

    test('a file still being written waits for the next scan', () async {
      final c = build();
      final fresh = _now.subtract(const Duration(seconds: 5));
      platform.entries.add(
        _doc('d1', 'new.mp3', modified: fresh.millisecondsSinceEpoch),
      );
      final controller0 = await controller(c);
      final first = await controller0.choose();
      expect(first.added, 0);
      expect(platform.staged, isEmpty);
    });

    test('a revoked permission turns it off and says why', () async {
      final c = build();
      final controller0 = await watching(c);
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.revoked,
      );
      final result = await controller0.scan();
      expect(result.problem, WatchedFolderProblem.revoked);
      expect(result.added, 0);
      expect(store.folder, isNull);
      expect(store.problem, WatchedFolderProblem.revoked);
      expect(platform.released, [_tree.uri]);
      final state = c.read(watchedFolderProvider).value!;
      expect(state.folder, isNull);
      expect(state.problem, WatchedFolderProblem.revoked);
      // Nothing is scanned any more.
      platform.listError = null;
      platform.listed.clear();
      await controller0.scan();
      expect(platform.listed, isEmpty);
    });

    test('a missing folder turns it off and says why', () async {
      final c = build();
      final controller0 = await watching(c);
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.missing,
      );
      final result = await controller0.scan();
      expect(result.problem, WatchedFolderProblem.missing);
      expect(store.folder, isNull);
      expect(store.problem, WatchedFolderProblem.missing);
    });

    test('with no folder chosen nothing is listed', () async {
      final c = build();
      final result = await (await controller(c)).scan();
      expect(result.added, 0);
      expect(platform.listed, isEmpty);
    });

    test('where the platform has no folder access nothing happens', () async {
      final c = build(available: false);
      store.folder = _tree;
      final result = await (await controller(c)).scan();
      expect(result.added, 0);
      expect(platform.listed, isEmpty);
    });

    test('is skipped while another import runs, and nothing is lost', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      store.folder = _tree;
      final controller0 = await controller(c);
      library.hold = Completer<void>();
      final other = c.read(myFilesImportProvider.notifier).importFiles([
        const PickedAudio(path: '/x/other.mp3', name: 'other.mp3'),
      ]);
      await Future<void>.delayed(Duration.zero);
      final skipped = await controller0.scan();
      expect(skipped.added, 0);
      expect(platform.staged, isEmpty);
      library.hold!.complete();
      await other;
      final later = await controller0.scan();
      expect(later.added, 1);
    });

    test('a platform error other than revoked/missing is not fatal', () async {
      final c = build();
      final controller0 = await watching(c);
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.pickFailed,
      );
      final result = await controller0.scan();
      expect(result.added, 0);
      expect(result.problem, isNull);
      expect(store.folder, _tree);
    });
  });

  group('stopping', () {
    test('releases the permission and forgets the folder', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      await controller0.stop();
      expect(platform.released, [_tree.uri]);
      expect(store.folder, isNull);
      expect(c.read(watchedFolderProvider).value!.folder, isNull);
    });

    test('what was imported stays remembered for that folder', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      final controller0 = await controller(c);
      await controller0.choose();
      await controller0.stop();
      library.imported.clear();
      final again = await controller0.choose();
      expect(again.added, 0);
      expect(library.imported, isEmpty);
    });
  });
}
