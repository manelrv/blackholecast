import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/local_files/watched_folder_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../support/staging_area.dart';
import '../../support/fake_local_files.dart';

/// A watched-folder import (T7: the ledger is written in the import's own
/// transaction) against the library's delete step (T9: one mutex, an import
/// registers under it).
void main() {
  late Directory root;
  late AppDatabase db;
  late DriftLocalFileLibrary library;
  late SettingsWatchedFolderStore ledger;

  setUp(() {
    root = Directory.systemTemp.createTempSync('local_watched_delete_');
    db = AppDatabase(NativeDatabase.memory());
    library = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${root.path}/audio'),
    );
    ledger = SettingsWatchedFolderStore(db);
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });

  File mp3(String name) => File('${root.path}/$name')
    ..writeAsBytesSync([
      for (var i = 0; i < 8; i++) ...[
        0xff,
        0xfb,
        0x90,
        0,
        ...List.filled(413, 0),
      ],
    ]);

  const tree = 'content://tree/M';

  test('an import with a ledger write that starts during a delete step waits '
      'for it, then adds the row and the ledger entry together', () async {
    final first = await library.import(mp3('a.mp3').path);
    final inside = Completer<void>();
    final finish = Completer<void>();
    final step = library.deleteIf(first.id, (_) async {
      inside.complete();
      await finish.future;
      return true;
    });
    await inside.future;
    final import = library.import(
      mp3('b.mp3').path,
      originalName: 'b.mp3',
      inTransaction: () => ledger.markImported(tree, {'d1': 5}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(library.isImporting, isFalse, reason: 'not registered mid-step');
    finish.complete();
    expect(await step, isTrue);
    final added = await import;
    expect(await library.get(first.id), isNull);
    expect(await library.get(added.id), isNotNull);
    expect(File(added.path).existsSync(), isTrue);
    expect(await ledger.imported(tree), {'d1': 5});
    expect(library.isImporting, isFalse);
  });

  test('a failing ledger write rolls the import back, releases the mutex '
      'and the next delete step runs', () async {
    final first = await library.import(mp3('a.mp3').path);
    await expectLater(
      library.import(
        mp3('b.mp3').path,
        originalName: 'b.mp3',
        inTransaction: () async {
          await ledger.markImported(tree, {'d1': 5});
          throw StateError('boom');
        },
      ),
      throwsA(isA<StateError>()),
    );
    expect(library.isImporting, isFalse);
    expect(await ledger.imported(tree), isEmpty);
    expect((await db.select(db.localFiles).get()).length, 1);
    expect(await library.deleteIf(first.id, (_) async => true), isTrue);
  });

  test('removeStrays during a watched import keeps its copy until the '
      'commit', () async {
    final gate = Completer<void>();
    final started = Completer<void>();
    final import = library.import(
      mp3('b.mp3').path,
      originalName: 'b.mp3',
      inTransaction: () async {
        started.complete();
        await gate.future;
        await ledger.markImported(tree, {'d1': 5});
      },
    );
    await started.future;
    // The sweep reads the table, which the open transaction holds: it
    // finishes only after the commit.
    final sweep = library.removeStrays();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    final added = await import;
    await sweep;
    expect(File(added.path).existsSync(), isTrue);
    expect(await ledger.imported(tree), {'d1': 5});
  });

  test('Stop fences a watched file queued behind deleteIf', () async {
    final area = StagingArea.create();
    final scratch = area.file('staged', mp3('b.mp3').readAsBytesSync());
    final first = await library.import(mp3('a.mp3').path);
    final c = ProviderContainer(
      overrides: [
        localFileLibraryProvider.overrideWithValue(library),
        incomingAudioGuardProvider.overrideWithValue(area.guard),
        importFolderStoreProvider.overrideWithValue(MemoryImportFolderStore()),
      ],
    );
    addTearDown(c.dispose);
    final importer = c.read(myFilesImportProvider.notifier);
    final holding = Completer<void>();
    final release = Completer<void>();
    final step = library.deleteIf(first.id, (_) async {
      holding.complete();
      await release.future;
      return false;
    });
    await holding.future;
    var current = true;
    final staged = Completer<void>();
    final batch = importer.importFiles(
      const [PickedAudio(path: null, name: 'b.mp3')],
      stage: (_) async {
        staged.complete();
        return scratch.path;
      },
      isCurrent: () => current,
      inTransaction: (_) => ledger.markImported(tree, {'d1': 5}),
    );
    await staged.future;
    await Future<void>.delayed(
      Duration.zero,
    ); // sync FS guard/microtasks finish
    final importingBeforeStop = library.isImporting;
    current = false; // same synchronous generation fence as Stop/replacement
    release.complete();
    expect(await step, isFalse);
    final outcomes = await batch;
    final feedback = c.read(myFilesImportProvider);
    importer.dismiss();
    expect(importingBeforeStop, isFalse);
    expect((await db.select(db.localFiles).get()).map((row) => row.id), [
      first.id,
    ]);
    expect(await ledger.imported(tree), isEmpty);
    expect(outcomes, [LocalFileImportFailure.unreadable]);
    expect(feedback.errors, isEmpty);
    expect(scratch.existsSync(), isFalse);
    expect(File(first.path).readAsBytesSync(), mp3('a.mp3').readAsBytesSync());
  });
}
