import 'dart:io';

import 'package:blackholecast/data/database/linux_database_location.dart';
import 'package:flutter_test/flutter_test.dart';

const _file = 'blackholecast.sqlite';

void main() {
  late Directory root;
  late Directory docs;
  late Directory support;
  late List<String> log;

  setUp(() {
    root = Directory.systemTemp.createTempSync('bhc_linux_db_');
    docs = Directory('${root.path}/Documents')..createSync();
    support = Directory('${root.path}/support');
    log = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<Directory> resolve({
    Future<Directory> Function()? documents,
    Future<Directory> Function()? supportDir,
    FileSystemEntityType Function(String path)? typeOf,
  }) => linuxDeviceDatabaseDirectory(
    documents: documents ?? () async => docs,
    support: supportDir ?? () async => support,
    typeOf: typeOf,
    log: log.add,
  );

  test('the old file is in Documents: it keeps being used there, nothing '
      'else is touched and nothing is created in the support folder', () async {
    File('${docs.path}/$_file').writeAsStringSync('old');

    final dir = await resolve();

    expect(dir.path, docs.path);
    expect(File('${docs.path}/$_file').readAsStringSync(), 'old');
    expect(docs.listSync().map((e) => e.path), ['${docs.path}/$_file']);
    expect(support.existsSync(), isFalse);
  });

  test('a dangling link at the file name counts as the old file: Documents '
      'is used', () async {
    Link('${docs.path}/$_file').createSync('${root.path}/gone.sqlite');

    final dir = await resolve();

    expect(dir.path, docs.path);
    expect(support.existsSync(), isFalse);
    expect(
      FileSystemEntity.typeSync('${docs.path}/$_file', followLinks: false),
      FileSystemEntityType.link,
    );
  });

  test('nothing in Documents: the support folder is used', () async {
    final dir = await resolve();

    expect(dir.path, support.path);
    expect(docs.listSync(), isEmpty);
  });

  test('the check of Documents throws: Documents is used', () async {
    final dir = await resolve(
      typeOf: (_) => throw const FileSystemException('denied'),
    );

    expect(dir.path, docs.path);
    expect(support.existsSync(), isFalse);
    expect(log, isNotEmpty);
  });

  test('the support folder lookup throws: Documents is used', () async {
    final dir = await resolve(
      supportDir: () async => throw StateError('no support folder'),
    );

    expect(dir.path, docs.path);
    expect(log, isNotEmpty);
  });

  test('the Documents lookup throws: the error propagates', () async {
    await expectLater(
      resolve(documents: () async => throw StateError('no documents')),
      throwsA(isA<StateError>()),
    );
    expect(support.existsSync(), isFalse);
  });

  test('the check looks at the entry itself, not at what a link points '
      'to', () async {
    String? asked;
    await resolve(
      typeOf: (path) {
        asked = path;
        return FileSystemEntityType.notFound;
      },
    );

    expect(asked, '${docs.path}/$_file');
  });
}
