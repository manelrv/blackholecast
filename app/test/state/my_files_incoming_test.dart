import 'dart:async';
import 'dart:io';

import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_local_files.dart';
import '../support/staging_area.dart';

void main() {
  late FakeLocalFileLibrary library;
  late MemoryImportFolderStore store;
  late StagingArea area;

  setUp(() => area = StagingArea.create());

  ProviderContainer build() {
    library = FakeLocalFileLibrary();
    store = MemoryImportFolderStore('/old');
    final c = ProviderContainer(
      overrides: [
        localFileLibraryProvider.overrideWithValue(library),
        importFolderStoreProvider.overrideWithValue(store),
        incomingAudioGuardProvider.overrideWithValue(area.guard),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  File scratchFile(String name) =>
      File('${area.dir.path}/$name')..writeAsBytesSync([1]);

  test('a temporary file is deleted after it was imported, and its folder is '
      'not remembered', () async {
    final c = build();
    final file = scratchFile('a.tmp');
    final out = await c.read(myFilesImportProvider.notifier).importFiles([
      PickedAudio(path: file.path, name: 'My song.mp3'),
    ], temporary: true);
    expect(out, [null]);
    expect(library.imported, ['My song.mp3']);
    expect(file.existsSync(), isFalse);
    expect(store.folder, '/old');
    expect(c.read(myFilesImportProvider).added, 1);
  });

  test('a temporary file that is refused is deleted too, with the refusal '
      'shown and returned', () async {
    final c = build();
    final file = scratchFile('b.tmp');
    final out = await c.read(myFilesImportProvider.notifier).importFiles([
      PickedAudio(path: file.path, name: 'photo.jpg'),
    ], temporary: true);
    expect(out, [LocalFileImportFailure.unsupported]);
    expect(file.existsSync(), isFalse);
    final state = c.read(myFilesImportProvider);
    expect(state.added, 0);
    expect(state.errors.single.name, 'photo.jpg');
    expect(state.errors.single.failure, LocalFileImportFailure.unsupported);
  });

  test('a file without a path (native could not copy it) is refused as '
      'unreadable', () async {
    final c = build();
    final out = await c.read(myFilesImportProvider.notifier).importFiles([
      const PickedAudio(path: null, name: 'a.mp3'),
    ], temporary: true);
    expect(out, [LocalFileImportFailure.unreadable]);
    expect(library.imported, isEmpty);
  });

  test('a non-temporary file is left where it is (the picker path)', () async {
    final c = build();
    final file = scratchFile('c.mp3');
    await c.read(myFilesImportProvider.notifier).importFiles([
      PickedAudio(path: file.path, name: 'c.mp3'),
    ]);
    expect(file.existsSync(), isTrue);
    expect(store.folder, area.dir.path);
  });

  test('files that arrive while a batch runs join it, in order', () async {
    final c = build();
    library.hold = Completer<void>();
    final notifier = c.read(myFilesImportProvider.notifier);
    final first = notifier.importFiles([
      PickedAudio(path: scratchFile('1.tmp').path, name: 'one.mp3'),
    ], temporary: true);
    await Future<void>.delayed(Duration.zero);
    final second = await notifier.importFiles([
      PickedAudio(path: scratchFile('2.tmp').path, name: 'two.mp3'),
    ], temporary: true);
    expect(second, isEmpty);
    expect(c.read(myFilesImportProvider).running, isTrue);
    library.hold!.complete();
    expect(await first, [null]);
    expect(library.imported, ['one.mp3', 'two.mp3']);
    final state = c.read(myFilesImportProvider);
    expect(state.added, 2);
    expect(state.total, 2);
    expect(state.running, isFalse);
    expect(area.dir.listSync(), isEmpty);
  });

  test('stage copies one file at a time, when its turn comes', () async {
    final c = build();
    final calls = <int>[];
    final out = await c
        .read(myFilesImportProvider.notifier)
        .importFiles(
          const [
            PickedAudio(path: null, name: 'one.mp3'),
            PickedAudio(path: null, name: 'two.mp3'),
          ],
          stage: (i) async {
            calls.add(i);
            // The previous scratch copy is gone before the next is made.
            expect(area.dir.listSync(), isEmpty);
            return scratchFile('s$i.tmp').path;
          },
        );
    expect(out, [null, null]);
    expect(calls, [0, 1]);
    expect(library.imported, ['one.mp3', 'two.mp3']);
    expect(area.dir.listSync(), isEmpty);
    expect(store.folder, '/old');
  });

  test('a stage that throws is an unreadable file, the others go on', () async {
    final c = build();
    final out = await c
        .read(myFilesImportProvider.notifier)
        .importFiles(
          const [
            PickedAudio(path: null, name: 'one.mp3'),
            PickedAudio(path: null, name: 'two.mp3'),
          ],
          stage: (i) async {
            if (i == 0) throw StateError('gone');
            return scratchFile('s$i.tmp').path;
          },
        );
    expect(out, [LocalFileImportFailure.unreadable, null]);
  });

  test('a staged batch that finds another one running does nothing', () async {
    final c = build();
    library.hold = Completer<void>();
    final notifier = c.read(myFilesImportProvider.notifier);
    final first = notifier.importFiles([
      PickedAudio(path: scratchFile('1.tmp').path, name: 'one.mp3'),
    ], temporary: true);
    await Future<void>.delayed(Duration.zero);
    var staged = 0;
    final out = await notifier.importFiles(const [
      PickedAudio(path: null, name: 'two.mp3'),
    ], stage: (i) async => '${area.dir.path}/${++staged}');
    expect(out, isEmpty);
    library.hold!.complete();
    await first;
    expect(staged, 0);
    expect(library.imported, ['one.mp3']);
  });

  test('a path outside the private folder is never read or deleted', () async {
    final c = build();
    final outside = File('${area.outside.path}/mine.mp3')
      ..writeAsBytesSync([1]);
    final out = await c.read(myFilesImportProvider.notifier).importFiles([
      PickedAudio(path: outside.path, name: 'mine.mp3'),
    ], temporary: true);
    expect(out, [LocalFileImportFailure.unreadable]);
    expect(library.imported, isEmpty);
    expect(outside.existsSync(), isTrue);
  });

  test(
    'a link out of the private folder is never followed or deleted',
    () async {
      final c = build();
      final target = File('${area.outside.path}/secret.mp3')
        ..writeAsBytesSync([1]);
      final link = Link('${area.dir.path}/l')..createSync(target.path);
      final out = await c.read(myFilesImportProvider.notifier).importFiles([
        PickedAudio(path: link.path, name: 'secret.mp3'),
      ], temporary: true);
      expect(out, [LocalFileImportFailure.unreadable]);
      expect(library.imported, isEmpty);
      expect(target.existsSync(), isTrue);
    },
  );

  test('a file native refused as too large is shown as such', () async {
    final c = build();
    final out = await c.read(myFilesImportProvider.notifier).importFiles(const [
      PickedAudio(
        path: null,
        name: 'huge.wav',
        refusal: LocalFileImportFailure.tooLarge,
      ),
    ], temporary: true);
    expect(out, [LocalFileImportFailure.tooLarge]);
    expect(library.imported, isEmpty);
    expect(
      c.read(myFilesImportProvider).errors.single.failure,
      LocalFileImportFailure.tooLarge,
    );
  });

  test(
    'a refusal stays when a later batch is imported, until dismissed',
    () async {
      final c = build();
      final notifier = c.read(myFilesImportProvider.notifier);
      await notifier.importFiles([
        PickedAudio(path: scratchFile('1').path, name: 'photo.jpg'),
      ], temporary: true);
      await notifier.importFiles([
        PickedAudio(path: scratchFile('2').path, name: 'song.mp3'),
      ], temporary: true);
      final state = c.read(myFilesImportProvider);
      expect(state.added, 1);
      expect(state.errors.map((e) => e.name), ['photo.jpg']);
      notifier.dismiss();
      expect(c.read(myFilesImportProvider).errors, isEmpty);
    },
  );

  test('onFileDone runs after each file, before the next one starts', () async {
    final c = build();
    final seen = <String>[];
    await c
        .read(myFilesImportProvider.notifier)
        .importFiles(
          const [
            PickedAudio(path: null, name: 'one.mp3'),
            PickedAudio(path: null, name: 'bad.jpg'),
            PickedAudio(path: null, name: 'two.mp3'),
          ],
          stage: (i) async {
            seen.add('stage$i');
            return scratchFile('s$i').path;
          },
          onFileDone: (i, outcome) async => seen.add('done$i:${outcome?.name}'),
        );
    expect(seen, [
      'stage0',
      'done0:null',
      'stage1',
      'done1:unsupported',
      'stage2',
      'done2:null',
    ]);
  });

  test('a stage that skips leaves no refusal behind', () async {
    final c = build();
    final out = await c.read(myFilesImportProvider.notifier).importFiles(const [
      PickedAudio(path: null, name: 'one.mp3'),
    ], stage: (i) async => throw const ImportSkipped());
    expect(out, [LocalFileImportFailure.unreadable]);
    expect(c.read(myFilesImportProvider).errors, isEmpty);
  });

  test(
    'a caller that gave up is not imported and leaves nothing behind',
    () async {
      final c = build();
      var current = true;
      final out = await c
          .read(myFilesImportProvider.notifier)
          .importFiles(
            const [PickedAudio(path: null, name: 'one.mp3')],
            stage: (i) async {
              final file = scratchFile('s');
              current =
                  false; // the watch is stopped while the file is verified
              return file.path;
            },
            isCurrent: () => current,
          );
      expect(out, [LocalFileImportFailure.unreadable]);
      expect(library.imported, isEmpty);
      expect(area.dir.listSync(), isEmpty);
      expect(c.read(myFilesImportProvider).errors, isEmpty);
    },
  );

  test('inTransaction runs with the commit of each added file only', () async {
    final c = build();
    final seen = <int>[];
    await c
        .read(myFilesImportProvider.notifier)
        .importFiles(
          const [
            PickedAudio(path: null, name: 'one.mp3'),
            PickedAudio(path: null, name: 'bad.jpg'),
          ],
          stage: (i) async => scratchFile('s$i').path,
          inTransaction: (i) async => seen.add(i),
        );
    expect(seen, [0]);
  });

  test('a failing inTransaction refuses that file as unreadable, nothing is '
      'added', () async {
    final c = build();
    final out = await c
        .read(myFilesImportProvider.notifier)
        .importFiles(
          const [PickedAudio(path: null, name: 'one.mp3')],
          stage: (i) async => scratchFile('s$i').path,
          inTransaction: (i) async => throw StateError('db'),
        );
    expect(out, [LocalFileImportFailure.unreadable]);
    expect(library.imported, isEmpty);
    expect(area.dir.listSync(), isEmpty);
  });

  test(
    'the "added" timer of an older batch never dismisses a newer refusal',
    () async {
      final gate = Completer<void>();
      final folders = _SlowFolderStore(gate);
      final c = ProviderContainer(
        overrides: [
          localFileLibraryProvider.overrideWithValue(
            library = FakeLocalFileLibrary(),
          ),
          importFolderStoreProvider.overrideWithValue(folders),
          incomingAudioGuardProvider.overrideWithValue(area.guard),
        ],
      );
      addTearDown(c.dispose);
      final notifier = c.read(myFilesImportProvider.notifier);
      // Batch 1 (a picked file) succeeds, then waits to store its folder.
      final first = notifier.importFiles([
        PickedAudio(path: scratchFile('1').path, name: 'one.mp3'),
      ]);
      await pumpEventQueue();
      // Batch 2 starts and ends with a refusal while that write is pending.
      await notifier.importFiles([
        PickedAudio(path: scratchFile('2').path, name: 'photo.jpg'),
      ], temporary: true);
      expect(c.read(myFilesImportProvider).errors, hasLength(1));
      gate.complete();
      await first;
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(c.read(myFilesImportProvider).errors, hasLength(1));
    },
  );
}

class _SlowFolderStore extends MemoryImportFolderStore {
  _SlowFolderStore(this._gate);
  final Completer<void> _gate;

  @override
  Future<void> write(String folder) async {
    await _gate.future;
    await super.write(folder);
  }
}
