import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// Gates statements so a test can pause the library between two of its reads.
class _Gates extends QueryInterceptor {
  /// While set, the next select of `local_files` finishes, then waits here.
  Completer<void>? afterSelect;
  Completer<void>? selectReached;

  /// While set, the next insert into `local_files` waits here, or fails.
  Completer<void>? beforeInsert;
  Completer<void>? insertReached;
  Object? insertError;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await executor.runSelect(statement, args);
    final gate = afterSelect;
    if (gate != null && statement.contains('"local_files"')) {
      afterSelect = null;
      selectReached?.complete();
      await gate.future;
    }
    return rows;
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (statement.contains('"local_files"')) {
      final gate = beforeInsert;
      if (gate != null) {
        beforeInsert = null;
        insertReached?.complete();
        await gate.future;
      }
      final error = insertError;
      if (error != null) throw error;
    }
    return executor.runInsert(statement, args);
  }
}

Uint8List _mp3() => Uint8List.fromList([
  for (var i = 0; i < 8; i++) ...[
    0xff,
    0xfb,
    0x90,
    0x00,
    ...List.filled(413, 0),
  ],
]);

void main() {
  late Directory scratch;
  late Directory storage;
  late AppDatabase db;
  late DriftLocalFileLibrary library;
  late _Gates gates;

  File source(String name, List<int> bytes) =>
      File('${scratch.path}/$name')..writeAsBytesSync(bytes);

  List<String> stored() => storage.existsSync()
      ? storage.listSync().map((e) => e.path.split('/').last).toList()
      : <String>[];

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('local_files_races');
    storage = Directory('${scratch.path}/my_files');
    gates = _Gates();
    db = AppDatabase(NativeDatabase.memory().interceptWith(gates));
    library = DriftLocalFileLibrary(db, directory: () async => storage);
  });

  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  test('startup cleanup paused right after it read the claims cannot delete '
      'the copy of an import that completes meanwhile', () async {
    final first = await library.import(source('a.mp3', _mp3()).path);
    final resume = Completer<void>();
    gates.afterSelect = resume;
    gates.selectReached = Completer<void>();
    final cleanup = library.removeStrays();
    await gates.selectReached!.future;

    final second = await library.import(source('b.mp3', _mp3()).path);
    resume.complete();
    await cleanup;

    expect(File(second.path).existsSync(), isTrue);
    expect(File(first.path).existsSync(), isTrue);
    expect(await library.get(second.id), isNotNull);
  });

  test(
    'an insert that fails removes the copy and never changes the source',
    () async {
      final src = source('a.mp3', _mp3());
      final before = src.readAsBytesSync();
      gates.insertError = StateError('disk full');

      await expectLater(library.import(src.path), throwsStateError);

      expect(stored(), isEmpty);
      expect(src.readAsBytesSync(), before);
      expect(await db.select(db.localFiles).get(), isEmpty);
    },
  );

  test('an original name with path segments cannot choose where the copy '
      'goes or what a delete removes', () async {
    final src = source('a.mp3', _mp3());
    final sibling = File('${scratch.path}/sibling.mp3')
      ..writeAsBytesSync([1, 2, 3]);

    final file = await library.import(src.path, originalName: '../sibling.mp3');
    expect(file.originalName, 'sibling.mp3');
    expect(File(file.path).parent.path, storage.path);
    expect(sibling.readAsBytesSync(), [1, 2, 3]);
    expect(src.existsSync(), isTrue);

    await library.delete(file.id);
    expect(sibling.readAsBytesSync(), [1, 2, 3]);
    expect(src.existsSync(), isTrue);
    expect(stored(), isEmpty);
  });

  test('cleanup that starts while an import is storing its row waits for the '
      'commit and keeps the copy', () async {
    gates.beforeInsert = Completer<void>();
    gates.insertReached = Completer<void>();
    final release = gates.beforeInsert!;
    final importing = library.import(source('a.mp3', _mp3()).path);
    await gates.insertReached!.future;

    // The row is stored in a transaction (with the caller's write): cleanup's
    // read of `local_files` waits for that commit instead of racing it.
    final cleanup = library.removeStrays();
    await pumpEventQueue();
    expect(stored(), hasLength(1), reason: 'the in-flight copy is kept');

    release.complete();
    final file = await importing;
    await cleanup;
    expect(stored(), hasLength(1), reason: 'and kept after the commit');
    expect(File(file.path).existsSync(), isTrue);
    expect(await library.get(file.id), isNotNull);
  });

  test('a WebP image named .wav is not audio', () async {
    final webp = Uint8List.fromList([
      ...'RIFF'.codeUnits,
      0x1a,
      0,
      0,
      0,
      ...'WEBP'.codeUnits,
      ...'VP8 '.codeUnits,
      ...List.filled(40, 0),
    ]);
    final src = source('selected.wav', webp);

    await expectLater(
      library.import(src.path),
      throwsA(
        isA<LocalFileImportException>().having(
          (e) => e.failure,
          'failure',
          LocalFileImportFailure.unsupported,
        ),
      ),
    );
    expect(await db.select(db.localFiles).get(), isEmpty);
    expect(stored(), isEmpty);
  });

  test(
    'every accepted format refuses a file of that name with other content',
    () async {
      for (final ext in localFileExtensions) {
        final src = source('x.$ext', Uint8List.fromList(List.filled(600, 7)));
        await expectLater(
          library.import(src.path),
          throwsA(isA<LocalFileImportException>()),
          reason: ext,
        );
      }
      expect(stored(), isEmpty);
    },
  );
}
