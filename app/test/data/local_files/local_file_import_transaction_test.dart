import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/local_files/watched_folder_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The caller's write (the watched-folder ledger) is part of the transaction
/// that commits the My files row: both happen or neither does.
void main() {
  late Directory root;
  late AppDatabase db;
  late DriftLocalFileLibrary library;
  late SettingsWatchedFolderStore ledger;

  setUp(() {
    root = Directory.systemTemp.createTempSync('local_import_tx_');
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

  Future<int> rows() async => (await db.select(db.localFiles).get()).length;

  test('the row and the caller write commit together', () async {
    final file = await library.import(
      mp3('a.mp3').path,
      originalName: 'a.mp3',
      inTransaction: () => ledger.markImported('content://tree/M', {'d1': 5}),
    );
    expect(await rows(), 1);
    expect(await library.get(file.id), isNotNull);
    expect(await ledger.imported('content://tree/M'), {'d1': 5});
  });

  test('a failing caller write rolls the import back: no row, no copy, and '
      'what it wrote is gone', () async {
    await expectLater(
      library.import(
        mp3('a.mp3').path,
        originalName: 'a.mp3',
        inTransaction: () async {
          await ledger.markImported('content://tree/M', {'d1': 5});
          throw StateError('boom');
        },
      ),
      throwsA(isA<StateError>()),
    );
    expect(await rows(), 0);
    expect(await ledger.imported('content://tree/M'), isEmpty);
    final audio = Directory('${root.path}/audio');
    expect(audio.existsSync() ? audio.listSync() : [], isEmpty);
  });

  test('an unsupported file never runs the caller write', () async {
    var ran = false;
    final bad = File('${root.path}/x.mp3')..writeAsBytesSync([1, 2, 3]);
    await expectLater(
      library.import(
        bad.path,
        originalName: 'x.mp3',
        inTransaction: () async => ran = true,
      ),
      throwsA(isA<Object>()),
    );
    expect(ran, isFalse);
  });
}
