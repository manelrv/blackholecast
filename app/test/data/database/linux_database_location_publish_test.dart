import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/database/linux_database_location.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'S12 c: a second process cannot use the target before publication finishes',
    () async {
      resetLinuxDeviceDatabaseDirectory();
      final root = Directory.systemTemp.createTempSync('publish-lock');
      addTearDown(() => root.deleteSync(recursive: true));
      final docs = Directory('${root.path}/Documents')..createSync();
      final support = Directory('${root.path}/support')..createSync();
      final old = '${docs.path}/blackholecast.sqlite';
      final connection = sqlite3.open(old);
      connection.execute('CREATE TABLE saved(value TEXT)');
      connection.execute("INSERT INTO saved VALUES ('committed')");
      connection.close();
      final writer = File('${root.path}/writer.dart')
        ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> args) async {
  final lock = await File('\${args[0]}.lock').open(mode: FileMode.append);
  await lock.lock(FileLock.blockingExclusive);
  File(args[1]).copySync('\${args[0]}.migrating');
  File('\${args[0]}.migrating').renameSync(args[0]);
  print('renamed');
  await stdin.first;
  await lock.close();
}
''');
      final process = await Process.start('dart', [
        writer.path,
        '${support.path}/blackholecast.sqlite',
        old,
      ]);
      addTearDown(process.kill);
      expect(
        await process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first,
        'renamed',
      );
      var finished = false;
      final path = linuxDeviceDatabaseDirectory(
        documents: () async => docs,
        support: () async => support,
      ).whenComplete(() => finished = true);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(finished, isFalse);
      } finally {
        process.stdin.writeln();
        await process.stdin.flush();
        await path.timeout(const Duration(seconds: 10));
      }
    },
    skip: Platform.isWindows,
  );

  test(
    'S12 b/d: a Documents lookup error must not select a fresh database',
    () async {
      resetLinuxDeviceDatabaseDirectory();
      final root = Directory.systemTemp.createTempSync('failed-lookup');
      addTearDown(() => root.deleteSync(recursive: true));
      final docs = Directory('${root.path}/Documents')..createSync();
      final support = Directory('${root.path}/support');
      const name = 'blackholecast.sqlite';
      File('${docs.path}/$name').writeAsStringSync('existing data');
      Directory? location;
      try {
        location = await linuxDeviceDatabaseDirectory(
          documents: () async => throw FileSystemException(
            'stat',
            docs.path,
            const OSError('Input/output error', 5),
          ),
          support: () async => support,
        );
      } on FileSystemException {
        // Safe if the old lookup itself fails: do not open a new database.
      }
      expect(location?.path, anyOf(isNull, docs.path));
    },
  );
}
