import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/local_files/auto_delete_store.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/local_files/local_files_episode_files.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_local_episode_files.dart';

/// Holds the next insert into `local_files` (an import that is running).
class _HoldInsert extends QueryInterceptor {
  Completer<void>? reached;
  Completer<void>? release;

  Completer<void>? commitReached;
  Completer<void>? commitRelease;

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    final gate = commitRelease;
    if (gate != null) {
      commitRelease = null;
      commitReached!.complete();
      await gate.future;
    }
    await super.commitTransaction(inner);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final gate = release;
    if (gate != null && statement.contains('"local_files"')) {
      release = null;
      reached?.complete();
      await gate.future;
    }
    return executor.runInsert(statement, args);
  }
}

/// `LocalFileLibrary.deleteIf`: the last check and the delete are one step
/// (S9: the user's only copy).
void main() {
  late Directory scratch;
  late Directory storage;
  late AppDatabase db;
  late _HoldInsert hold;
  late DriftLocalFileLibrary library;
  late DriftEpisodeStateRepository states;
  late SettingsAutoDeleteStore store;
  late LocalFile file;

  List<int> mp3() => [
    for (var i = 0; i < 8; i++) ...[
      0xff,
      0xfb,
      0x90,
      0,
      ...List.filled(413, 0),
    ],
  ];

  Future<LocalFile> add(String name) async {
    final src = File('${scratch.path}/$name.mp3')..writeAsBytesSync(mp3());
    return library.import(src.path);
  }

  setUp(() async {
    scratch = Directory.systemTemp.createTempSync('local_files_delete_if');
    storage = Directory('${scratch.path}/my_files');
    hold = _HoldInsert();
    db = AppDatabase(NativeDatabase.memory().interceptWith(hold));
    library = DriftLocalFileLibrary(db, directory: () async => storage);
    states = DriftEpisodeStateRepository(db);
    store = SettingsAutoDeleteStore(db);
    file = await add('a');
  });

  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  test('approved: the row, its state and its copy are gone', () async {
    await states.markPlayed(localFilesFeedUrl, file.id);
    expect(await library.deleteIf(file.id, (_) async => true), isTrue);
    expect(await library.get(file.id), isNull);
    expect(File(file.path).existsSync(), isFalse);
    expect(await states.get(localFilesFeedUrl, file.id), const EpisodeState());
  });

  test('refused: nothing changes', () async {
    await states.markPlayed(localFilesFeedUrl, file.id);
    expect(await library.deleteIf(file.id, (_) async => false), isFalse);
    expect(await library.get(file.id), isNotNull);
    expect(File(file.path).existsSync(), isTrue);
    expect((await states.get(localFilesFeedUrl, file.id)).played, isTrue);
  });

  test('a row that is gone is not deleted and asks nothing', () async {
    var asked = false;
    expect(
      await library.deleteIf('nope', (_) async {
        asked = true;
        return true;
      }),
      isFalse,
    );
    expect(asked, isFalse);
  });

  test('the check sees the row as stored now', () async {
    LocalFile? seen;
    await library.deleteIf(file.id, (current) async {
      seen = current;
      return false;
    });
    expect(seen!.id, file.id);
    expect(seen!.addedAt, file.addedAt);
    expect(seen!.sizeBytes, file.sizeBytes);
  });

  test('a Keep or a setting written while the check runs waits for the '
      'delete: it cannot slip between check and delete', () async {
    final inside = Completer<void>();
    final finish = Completer<void>();
    final step = library.deleteIf(file.id, (_) async {
      // The check reads the settings and the marks the way the service does.
      expect((await store.readMarks()).kept, isEmpty);
      inside.complete();
      await finish.future;
      return true;
    });
    await inside.future;
    var keepDone = false;
    final keep = store
        .updateMarks((m) => AutoDeleteMarks(kept: {file.id}))
        .then((_) => keepDone = true);
    var neverDone = false;
    final never = store
        .writeSettings(const AutoDeleteSettings())
        .then((_) => neverDone = true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(keepDone, isFalse, reason: 'Keep waits for the step');
    expect(neverDone, isFalse, reason: 'the setting waits for the step');

    finish.complete();
    expect(await step, isTrue);
    await Future.wait([keep, never]);
    expect(await library.get(file.id), isNull);
  });

  test('refuses while an import is running', () async {
    final src = File('${scratch.path}/b.mp3')..writeAsBytesSync(mp3());
    hold.reached = Completer<void>();
    hold.release = Completer<void>();
    final release = hold.release!;
    final import = library.import(src.path);
    await hold.reached!.future;
    expect(library.isImporting, isTrue);
    var asked = false;
    expect(
      await library.deleteIf(file.id, (_) async {
        asked = true;
        return true;
      }),
      isFalse,
    );
    expect(asked, isFalse);
    expect(File(file.path).existsSync(), isTrue);
    release.complete();
    await import;
    expect(library.isImporting, isFalse);
    expect(await library.deleteIf(file.id, (_) async => true), isTrue);
  });

  test('a copy that cannot be removed rolls everything back and throws; '
      'the next try deletes', () async {
    await states.markPlayed(localFilesFeedUrl, file.id);
    // A folder where the copy should be: deleting it as a file fails.
    File(file.path).deleteSync();
    Directory(file.path).createSync();
    File('${file.path}/inside').writeAsBytesSync([1]);

    await expectLater(
      library.deleteIf(file.id, (_) async => true),
      throwsA(isA<FileSystemException>()),
    );
    expect(await library.get(file.id), isNotNull);
    expect((await states.get(localFilesFeedUrl, file.id)).played, isTrue);

    Directory(file.path).deleteSync(recursive: true);
    // Already gone is success.
    expect(await library.deleteIf(file.id, (_) async => true), isTrue);
    expect(await library.get(file.id), isNull);
  });

  test('the menu delete is unchanged: row, state and copy', () async {
    await states.markPlayed(localFilesFeedUrl, file.id);
    await library.delete(file.id);
    expect(await library.get(file.id), isNull);
    expect(File(file.path).existsSync(), isFalse);
  });
  test(
    'a pinned file is refused, and asks nothing, until it is released',
    () async {
      library.pin(file.id);
      library.pin(file.id);
      var asked = false;
      expect(
        await library.deleteIf(file.id, (_) async {
          asked = true;
          return true;
        }),
        isFalse,
      );
      expect(asked, isFalse);
      library.unpin(file.id);
      expect(library.isPinned(file.id), isTrue, reason: 'counted');
      expect(await library.deleteIf(file.id, (_) async => true), isFalse);
      library.unpin(file.id);
      expect(library.isPinned(file.id), isFalse);
      expect(await library.deleteIf(file.id, (_) async => true), isTrue);
    },
  );

  test(
    'the pin the player takes (by feed URL and id) is the library pin',
    () async {
      final files = LocalFilesEpisodeFiles(library, FakeLocalEpisodeFiles());
      files.pin(localFilesFeedUrl, file.id);
      expect(library.isPinned(file.id), isTrue);
      expect(await library.deleteIf(file.id, (_) async => true), isFalse);
      files.unpin(localFilesFeedUrl, file.id);
      expect(library.isPinned(file.id), isFalse);
    },
  );

  test('a pin taken while the check runs (before the final look) cancels the '
      'step and everything comes back', () async {
    await states.markPlayed(localFilesFeedUrl, file.id);
    final deleted = await library.deleteIf(file.id, (_) async {
      // The player's pin lands after the first look; it is granted, and the
      // last look, after the rows are gone, sees it.
      expect(library.pin(file.id), isTrue);
      return true;
    });
    library.unpin(file.id);
    expect(deleted, isFalse);
    expect(await library.get(file.id), isNotNull);
    expect(File(file.path).existsSync(), isTrue);
    expect((await states.get(localFilesFeedUrl, file.id)).played, isTrue);
  });

  test('an import that starts while the step runs waits for it', () async {
    final inside = Completer<void>();
    final finish = Completer<void>();
    final step = library.deleteIf(file.id, (_) async {
      inside.complete();
      await finish.future;
      return true;
    });
    await inside.future;
    final src = File('${scratch.path}/c.mp3')..writeAsBytesSync(mp3());
    final import = library.import(src.path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(library.isImporting, isFalse, reason: 'not registered mid-step');
    finish.complete();
    expect(await step, isTrue);
    final added = await import;
    expect(File(added.path).existsSync(), isTrue);
    expect(library.isImporting, isFalse);
  });

  test('the copy waits in the trash until the commit: a failed commit puts '
      'it back, a good one removes it', () async {
    await db.customStatement(
      'CREATE TABLE guard (file_id TEXT REFERENCES local_files(id) '
      'DEFERRABLE INITIALLY DEFERRED)',
    );
    await db.customStatement('PRAGMA foreign_keys = ON');
    await db.customStatement('INSERT INTO guard (file_id) VALUES (?)', [
      file.id,
    ]);
    await expectLater(
      library.deleteIf(file.id, (_) async => true),
      throwsException,
    );
    expect(File(file.path).existsSync(), isTrue);
    expect(await library.get(file.id), isNotNull);
    expect(Directory('${storage.path}/.pending_delete').listSync(), isEmpty);

    await db.customStatement('DELETE FROM guard');
    expect(await library.deleteIf(file.id, (_) async => true), isTrue);
    expect(File(file.path).existsSync(), isFalse);
    expect(Directory('${storage.path}/.pending_delete').listSync(), isEmpty);
  });

  group('start-up recovery of an interrupted step', () {
    Directory trash() =>
        Directory('${storage.path}/.pending_delete')
          ..createSync(recursive: true);

    test('a trash file whose row still exists goes back', () async {
      final name = file.path.split('/').last;
      File(file.path).renameSync('${trash().path}/$name');
      await library.removeStrays();
      expect(File(file.path).existsSync(), isTrue);
      expect(trash().listSync(), isEmpty);
    });

    test('a trash file with no row is unlinked', () async {
      File('${trash().path}/gone.mp3').writeAsBytesSync([1]);
      await library.removeStrays();
      expect(trash().listSync(), isEmpty);
      expect(File(file.path).existsSync(), isTrue);
    });
  });

  // Adapted from the verifier's probe ("a pin granted before COMMIT keeps the
  // audio"). A pin cannot win once the commit has started: the rows are gone
  // and only the commit can bring them back. Parent decision: from the final
  // check until phase two ends a pin is REFUSED (the play fails as for a file
  // that is not there); a pin granted before the critical section makes the
  // step refuse and keeps the bytes. The gate is the verifier's, unchanged.
  test(
    'a pin asked while COMMIT is held is refused; the delete completes',
    () async {
      hold.commitReached = Completer<void>();
      final release = hold.commitRelease = Completer<void>();
      final step = library.deleteIf(file.id, (_) async => true);
      final held = await Future.any<bool>([
        hold.commitReached!.future.then((_) => true),
        step.then((_) => false),
      ]);
      expect(held, isTrue, reason: 'reach COMMIT after the final check');
      expect(library.pin(file.id), isFalse);
      expect(library.isPinned(file.id), isFalse, reason: 'nothing is held');
      release.complete();
      expect(await step, isTrue);
      expect(await library.get(file.id), isNull);
      expect(File(file.path).existsSync(), isFalse);
      // Once it is over a pin is granted again (for an id that is not stored it
      // holds nothing useful, but it is not refused).
      expect(library.pin(file.id), isTrue);
      library.unpin(file.id);
    },
  );

  test('a pin granted just before the critical section makes the step '
      'refuse and keeps the bytes', () async {
    final original = File(file.path).readAsBytesSync();
    expect(library.pin(file.id), isTrue);
    try {
      expect(await library.deleteIf(file.id, (_) async => true), isFalse);
      expect(await library.get(file.id), isNotNull);
      expect(File(file.path).readAsBytesSync(), original);
    } finally {
      library.unpin(file.id);
    }
  });

  test('a pin refused during the step is refused through the player route '
      'too: the files object says no and holds nothing', () async {
    final files = LocalFilesEpisodeFiles(library, FakeLocalEpisodeFiles());
    hold.commitReached = Completer<void>();
    final release = hold.commitRelease = Completer<void>();
    final step = library.deleteIf(file.id, (_) async => true);
    await hold.commitReached!.future;
    expect(files.pin(localFilesFeedUrl, file.id), isFalse);
    release.complete();
    await step;
    expect(await files.localPath(localFilesFeedUrl, file.id), isNull);
  });
}
