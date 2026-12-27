import 'dart:io';

import 'package:blackholecast/data/opml/opened_file_reader.dart';
import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:blackholecast/domain/data_import.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('opened_file_'));
  tearDown(() => dir.deleteSync(recursive: true));

  File sparse(String name, int length) {
    final file = File('${dir.path}/$name')..createSync();
    final raf = file.openSync(mode: FileMode.write);
    raf.truncateSync(length);
    raf.closeSync();
    return file;
  }

  test('reads the bytes and names the file by its base name', () async {
    final file = File('${dir.path}/Podcasts.opml')
      ..writeAsStringSync('<opml/>');
    final opened = await readOpenedFile(file.path);
    expect(opened.fileName, 'Podcasts.opml');
    expect(opened.bytes, '<opml/>'.codeUnits);
    expect(opened.failure, isNull);
    expect(opened.audio, isFalse);
  });

  test('an .opml over the OPML limit is tooLarge and is not read', () async {
    final opened = await readOpenedFile(
      sparse('big.opml', opmlMaxBytes + 1).path,
    );
    expect(opened.bytes, isNull);
    expect(opened.failure, OpenedOpmlFailure.tooLarge);
  });

  test('a .zip is held to the archive limit, not the OPML one', () async {
    final ok = await readOpenedFile(sparse('a.zip', opmlMaxBytes + 1).path);
    expect(ok.failure, isNull);
    expect(ok.bytes, hasLength(opmlMaxBytes + 1));
    final big = await readOpenedFile(
      sparse('b.zip', dataImportMaxArchiveBytes + 1).path,
    );
    expect(big.bytes, isNull);
    expect(big.failure, OpenedOpmlFailure.tooLarge);
  });

  test('a missing file is unreadable, with its name', () async {
    final opened = await readOpenedFile('${dir.path}/gone.opml');
    expect(opened.fileName, 'gone.opml');
    expect(opened.bytes, isNull);
    expect(opened.failure, OpenedOpmlFailure.unreadable);
  });
}
