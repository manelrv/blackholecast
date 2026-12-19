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

/// One batch that carries a dropped file (T6: the token is released per file)
/// and a watched-folder file (T7: the fence is asked per file).
void main() {
  late FakeLocalFileLibrary library;
  late StagingArea area;

  setUp(() => area = StagingArea.create());

  ProviderContainer build() {
    library = FakeLocalFileLibrary();
    final c = ProviderContainer(
      overrides: [
        localFileLibraryProvider.overrideWithValue(library),
        importFolderStoreProvider.overrideWithValue(
          MemoryImportFolderStore('/old'),
        ),
        incomingAudioGuardProvider.overrideWithValue(area.guard),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  File scratchFile(String name) =>
      File('${area.dir.path}/$name')..writeAsBytesSync([1]);

  test('a stopped watch drops only its own file: the dropped file that joined '
      'the batch is imported and its token released once', () async {
    final c = build();
    final notifier = c.read(myFilesImportProvider.notifier);
    final gate = Completer<void>();
    var watching = true;
    final settled = <String>[];
    final watch = notifier.importFiles(
      const [PickedAudio(path: null, name: 'watched.mp3')],
      stage: (i) async {
        await gate.future;
        return scratchFile('w').path;
      },
      isCurrent: () => watching,
    );
    await Future<void>.delayed(Duration.zero);
    // The drop joins the running batch.
    expect(
      await notifier.importFiles([
        PickedAudio(path: scratchFile('d.mp3').path, name: 'dropped.mp3'),
      ], onSettled: (f) => settled.add(f.name)),
      isEmpty,
    );
    watching = false; // Stop watching while its file waits.
    gate.complete();
    expect(await watch, [LocalFileImportFailure.unreadable]);
    expect(library.imported, ['dropped.mp3']);
    expect(settled, ['dropped.mp3']);
    final state = c.read(myFilesImportProvider);
    expect(state.added, 1);
    expect(state.errors, isEmpty, reason: 'a stopped watch shows no refusal');
    expect(area.dir.listSync().where((e) => e.path.endsWith('/w')), isEmpty);
  });

  test('a dropped file the platform refused still settles once, and the '
      'watched file beside it keeps its transaction', () async {
    final c = build();
    final notifier = c.read(myFilesImportProvider.notifier);
    final gate = Completer<void>();
    final settled = <String>[];
    final inTx = <int>[];
    final watch = notifier.importFiles(
      const [PickedAudio(path: null, name: 'watched.mp3')],
      stage: (i) async {
        await gate.future;
        return scratchFile('w').path;
      },
      inTransaction: (i) async => inTx.add(i),
    );
    await Future<void>.delayed(Duration.zero);
    await notifier.importFiles(const [
      PickedAudio(
        path: null,
        name: 'big.mp3',
        refusal: LocalFileImportFailure.unreadable,
      ),
    ], onSettled: (f) => settled.add(f.name));
    gate.complete();
    expect(await watch, [null]);
    expect(inTx, [0]);
    expect(settled, ['big.mp3']);
    final state = c.read(myFilesImportProvider);
    expect(state.added, 1);
    expect(state.errors.single.name, 'big.mp3');
  });
}
