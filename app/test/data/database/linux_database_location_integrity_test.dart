import 'dart:io';

import 'package:blackholecast/data/database/linux_database_location.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const name = 'blackholecast.sqlite';
String db(Directory directory) => '${directory.path}/$name';

void addRow(Directory dir, String value) {
  final connection = sqlite3.open(db(dir));
  try {
    connection.execute('CREATE TABLE IF NOT EXISTS committed(value TEXT)');
    connection.execute('INSERT INTO committed VALUES (?)', [value]);
  } finally {
    connection.close();
  }
}

List<Object?> rows(Directory dir) {
  final connection = sqlite3.open(db(dir), mode: OpenMode.readOnly);
  try {
    return connection
        .select('SELECT value FROM committed ORDER BY rowid')
        .map((r) => r['value'])
        .toList();
  } finally {
    connection.close();
  }
}

void main() {
  late Directory root, docs, support;
  late List<String> logs;
  setUp(() {
    resetLinuxDeviceDatabaseDirectory();
    root = Directory.systemTemp.createTempSync('t12');
    docs = Directory('${root.path}/Documents')..createSync();
    support = Directory('${root.path}/support');
    logs = [];
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<Directory> resolve({
    void Function(String)? step,
    void Function(String)? syncDirectory,
    Directory? from,
  }) => linuxDeviceDatabaseDirectory(
    documents: () async => from ?? docs,
    support: () async => support,
    step: step,
    syncDirectory: syncDirectory,
    log: logs.add,
  );

  test(
    'S12 a/c: a live Documents writer cannot lose an acknowledged commit',
    () async {
      addRow(docs, 'before snapshot');
      final fallback = await linuxDeviceDatabaseDirectory(
        documents: () async => docs,
        support: () async => throw const FileSystemException('no support'),
        log: logs.add,
      );
      expect(fallback.path, docs.path);
      final active = sqlite3.open(db(fallback));
      // The failed app instance remains open when a second instance migrates.
      resetLinuxDeviceDatabaseDirectory();
      addTearDown(active.close);
      active.execute('PRAGMA journal_mode=WAL');
      active.execute('PRAGMA wal_autocheckpoint=0');
      final chosen = await resolve(
        step: (step) {
          if (step == 'verified') {
            active.execute("INSERT INTO committed VALUES ('during migration')");
            expect(rows(docs), ['before snapshot', 'during migration']);
          }
        },
      );
      expect(rows(chosen), ['before snapshot', 'during migration']);
    },
    skip: Platform.isWindows,
  );

  test(
    'S12 b/c: a failed post-rename sync cannot publish a stale winner',
    () async {
      addRow(docs, 'before migration');
      final original = sha256.convert(File(db(docs)).readAsBytesSync());
      var calls = 0;
      final fallback = await resolve(
        syncDirectory: (path) {
          if (++calls == 2) {
            throw FileSystemException(
              'fsync',
              path,
              const OSError('Input/output error', 5),
            );
          }
        },
      );
      expect(fallback.path, docs.path);
      expect(sha256.convert(File(db(docs)).readAsBytesSync()), original);
      addRow(fallback, 'after fallback');
      resetLinuxDeviceDatabaseDirectory();
      final nextStart = await resolve();
      expect(rows(nextStart), ['before migration', 'after fallback']);
    },
    skip: Platform.isWindows,
  );

  test(
    'S12 b: a broken ancestor of the configured Documents is not absence',
    () async {
      final mount = Directory('${root.path}/disk')..createSync();
      final configured = Directory('${root.path}/redirected/Documents');
      final link = Link('${root.path}/redirected')..createSync(mount.path);
      configured.createSync();
      addRow(configured, 'saved on the removable disk');
      final recorded = sha256.convert(File(db(configured)).readAsBytesSync());
      link.updateSync('${root.path}/missing-mount');
      final chosen = await resolve(from: configured);
      link.updateSync(mount.path);
      expect(sha256.convert(File(db(configured)).readAsBytesSync()), recorded);
      expect(chosen.path, configured.path);
    },
    skip: Platform.isWindows,
  );

  test('S12 d: directory flush reports the native OS error', () async {
    addRow(docs, 'saved');
    final fallback = await resolve(
      step: (step) {
        if (step == 'renamed') support.renameSync('${support.path}.offline');
      },
    );
    expect(fallback.path, docs.path);
    expect(logs.single, contains(db(support)));
    expect(logs.single, contains('errno 2'));
  }, skip: Platform.isWindows);
}
