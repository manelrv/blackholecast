import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/local_files/auto_delete_store.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// Holds the next insert into `local_files` (an import that is running).
class _HoldInsert extends QueryInterceptor {
  Completer<void>? reached;
  Completer<void>? release;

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
}
