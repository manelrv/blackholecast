import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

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
  late AppDatabase db;
  late DriftLocalFileLibrary library;

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('local_rename_');
    db = AppDatabase(NativeDatabase.memory());
    library = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${scratch.path}/my_files'),
    );
  });
  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  test(
    'rename sets the display title and leaves file and tags alone',
    () async {
      final source = File('${scratch.path}/tune.mp3')..writeAsBytesSync(_mp3());
      final file = await library.import(source.path);
      await library.rename(file.id, '  My tune ');
      final renamed = (await library.get(file.id))!;
      expect(renamed.displayTitle, 'My tune');
      expect(renamed.title, 'tune');
      expect(renamed.episode.title, 'My tune');
      expect(File(renamed.path).existsSync(), isTrue);
      expect(source.existsSync(), isTrue);
      expect((await library.watchAll().first).single.displayTitle, 'My tune');
    },
  );

  test('a blank title takes the rename back', () async {
    final source = File('${scratch.path}/tune.mp3')..writeAsBytesSync(_mp3());
    final file = await library.import(source.path);
    await library.rename(file.id, 'Other');
    await library.rename(file.id, '   ');
    expect((await library.get(file.id))!.displayTitle, 'tune');
    await library.rename(file.id, 'Other');
    await library.rename(file.id, null);
    expect((await library.get(file.id))!.renamedTitle, isNull);
  });

  test('an unknown id changes nothing', () async {
    final source = File('${scratch.path}/tune.mp3')..writeAsBytesSync(_mp3());
    final file = await library.import(source.path);
    await library.rename('nope', 'X');
    expect((await library.get(file.id))!.displayTitle, 'tune');
  });
}
