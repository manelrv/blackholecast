import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/device_database.dart';
import 'package:blackholecast/data/database/linux_database_location.dart';
import 'package:crypto/crypto.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'wal_fixture.dart';

// State of the simultaneous-open test: the options travel to another isolate,
// so the lookup they hold must be a top-level function.
late Completer<void> _gate;
late Directory _docs;
late Directory _support;
var _documentsLookups = 0;

Future<Directory> _lookup() => linuxDeviceDatabaseDirectory(
  documents: () async {
    _documentsLookups++;
    await _gate.future;
    return _docs;
  },
  support: () async => _support,
);

Future<String> _tempPath() async => _support.path;

void main() {
  late Directory root, documents, support;
  late List<String> logs;

  setUp(() async {
    resetLinuxDeviceDatabaseDirectory();
    root = await Directory.systemTemp.createTemp('linux_db_location');
    documents = await Directory('${root.path}/Documents').create();
    // Not created: the move creates it.
    support = Directory('${root.path}/share/blackholecast');
    logs = [];
  });
  tearDown(() async {
    // A test may have made Documents unreadable.
    if (!Platform.isWindows) {
      await Process.run('chmod', ['-R', 'u+rwx', root.path]);
    }
    await root.delete(recursive: true);
  });

  Future<Directory> resolve({
    Directory? documentsDir,
    Future<Directory> Function()? supportLookup,
    void Function(String)? step,
    void Function(String)? syncDirectory,
    Map<int, String> Function(List<String>)? openElsewhere,
  }) => linuxDeviceDatabaseDirectory(
    documents: () async => documentsDir ?? documents,
    support: supportLookup ?? () async => support,
    log: logs.add,
    step: step,
    syncDirectory: syncDirectory,
    openElsewhere: openElsewhere,
  );

  Future<List<String>> hashes(Directory dir) async => [
    for (final s in ['', '-wal', '-shm'])
      if (await dbFile(dir, s).exists())
        sha256.convert(await dbFile(dir, s).readAsBytes()).toString(),
  ];

  List<String> names(Directory dir) =>
      dir.listSync().map((e) => e.path.split('/').last).toList()..sort();

  test(
    'old only (S12 a): a commit that lives only in the WAL is readable at '
    'the new place, the old files are gone and no staging file is left',
    () async {
      await seedUncheckpointedCommit(documents);
      expect(
        await readCommittedFlag(documents, Directory('${root.path}/b')),
        isTrue,
      );

      final dir = await resolve();

      expect(dir.path, support.path);
      expect(
        await readCommittedFlag(support, Directory('${root.path}/a')),
        isTrue,
      );
      for (final s in ['', '-wal', '-shm', '-journal']) {
        expect(dbFile(documents, s).existsSync(), isFalse, reason: s);
      }
      expect(names(support), [
        'blackholecast.sqlite',
        'blackholecast.sqlite.lock',
      ]);
      expect(logs, isEmpty);
    },
  );

  test(
    'old only (S12 a): a crash at every step leaves the old database or '
    'the new one complete, never a main file with its WAL elsewhere',
    () async {
      await seedUncheckpointedCommit(documents);
      final seen = <String, Directory>{};
      void step(String name) {
        // Synchronous copy of both folders at this very point.
        final at = Directory('${root.path}/at-$name')..createSync();
        for (final (label, dir) in [('old', documents), ('new', support)]) {
          final copy = Directory('${at.path}/$label')..createSync();
          for (final s in ['', '-wal', '-shm']) {
            if (dbFile(dir, s).existsSync()) {
              dbFile(dir, s).copySync(dbFile(copy, s).path);
            }
          }
        }
        seen[name] = at;
      }

      await resolve(step: step);

      expect(
        seen.keys,
        containsAll(['locked', 'snapshot', 'flushed', 'verified', 'renamed']),
      );
      for (final MapEntry(:key, :value) in seen.entries) {
        final old = Directory('${value.path}/old');
        final fresh = Directory('${value.path}/new');
        final oldOk =
            dbFile(old).existsSync() &&
            await readCommittedFlag(old, Directory('${value.path}/ro'));
        final newOk =
            dbFile(fresh).existsSync() &&
            await readCommittedFlag(fresh, Directory('${value.path}/rn'));
        expect(oldOk || newOk, isTrue, reason: 'after $key');
        if (dbFile(fresh).existsSync()) {
          expect(
            newOk,
            isTrue,
            reason: 'a new main file is always complete: $key',
          );
        }
        // A main file never sits in one folder with its WAL in the other.
        expect(
          dbFile(old).existsSync() || !dbFile(old, '-wal').existsSync(),
          isTrue,
          reason: 'old WAL without old main after $key',
        );
      }
    },
  );

  test('old only: the folder is flushed after the file is written and after '
      'the rename', () async {
    await seedUncheckpointedCommit(documents);
    final events = <String>[];
    await resolve(
      step: events.add,
      syncDirectory: (p) => events.add('sync ${p == support.path}'),
    );
    expect(events, [
      'locked',
      'snapshot',
      'sync true',
      'flushed',
      'verified',
      'renamed',
      'sync true',
      'synced',
      'old-deleted',
    ]);
  });

  test('new only: untouched, and used', () async {
    support.createSync(recursive: true);
    dbFile(support).writeAsStringSync('new');
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(dbFile(support).readAsStringSync(), 'new');
  });

  test('both: the new one is used and neither file is touched', () async {
    support.createSync(recursive: true);
    dbFile(support).writeAsStringSync('new');
    dbFile(documents).writeAsStringSync('old');
    dbFile(documents, '-wal').writeAsStringSync('oldwal');
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(dbFile(support).readAsStringSync(), 'new');
    expect(dbFile(support, '-wal').existsSync(), isFalse);
    expect(dbFile(documents).readAsStringSync(), 'old');
    expect(dbFile(documents, '-wal').readAsStringSync(), 'oldwal');
  });

  test('nothing: the support folder is used and nothing is created in '
      'Documents', () async {
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(documents.listSync(), isEmpty);
    expect(dbFile(support).existsSync(), isFalse);
  });

  test('Documents lookup throws (S12 b): as before the change the error '
      'reaches the caller; no support folder database is chosen', () async {
    await expectLater(
      linuxDeviceDatabaseDirectory(
        documents: () => throw const FileSystemException('no documents'),
        support: () async => support,
        log: logs.add,
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(dbFile(support).existsSync(), isFalse);
    expect(logs.single, contains('no documents'));
  });

  test('S12 a: another connection has the old database open (an instance '
      'that does not take our lock): nothing is moved, Documents is used and '
      'the log says why', () async {
    await seedUncheckpointedCommit(documents);
    final other = sqlite3.open(dbFile(documents).path);
    addTearDown(other.close);
    other.execute('SELECT 1 FROM sqlite_master');
    final dir = await resolve();
    expect(dir.path, documents.path);
    expect(dbFile(support).existsSync(), isFalse);
    expect(names(support), ['blackholecast.sqlite.lock']);
    expect(logs.single, contains('another connection'));
    expect(logs.single, contains(documents.path));
    expect(dbFile(documents).existsSync(), isTrue);
  });

  test('S12 a: a commit by another connection that closed before the final '
      'check is detected: nothing is moved and the commit stays in '
      'Documents', () async {
    await seedUncheckpointedCommit(documents);
    final dir = await resolve(
      step: (s) {
        if (s == 'verified') {
          final other = sqlite3.open(dbFile(documents).path);
          other.execute('CREATE TABLE late(x)');
          other.close();
        }
      },
    );
    expect(dir.path, documents.path);
    expect(dbFile(support).existsSync(), isFalse);
    expect(logs.single, contains('changed during the move'));
    final check = sqlite3.open(dbFile(documents).path, mode: OpenMode.readOnly);
    addTearDown(check.close);
    expect(
      check.select("SELECT 1 FROM sqlite_master WHERE name='late'"),
      isNotEmpty,
    );
  });

  test('S12 a: another process has the old file open (idle, rollback '
      'mode): nothing is moved, Documents is used and the log names the '
      'process', () async {
    await seedUncheckpointedCommit(documents);
    List<String>? asked;
    final dir = await resolve(
      openElsewhere: (paths) {
        asked = paths;
        return {4242: dbFile(documents).path};
      },
    );
    expect(dir.path, documents.path);
    expect(dbFile(support).existsSync(), isFalse);
    expect(dbFile(documents).existsSync(), isTrue);
    expect(
      asked,
      containsAll([
        for (final s in ['', '-journal', '-wal', '-shm'])
          dbFile(documents, s).path,
      ]),
    );
    expect(logs.single, contains('4242'));
    expect(logs.single, contains(dbFile(documents).path));
  });

  test('S12 a: a process that opens the old file after the snapshot is '
      'found by the check before the rename: nothing is published', () async {
    await seedUncheckpointedCommit(documents);
    var calls = 0;
    final dir = await resolve(
      openElsewhere: (_) => ++calls == 1 ? {} : {7: dbFile(documents).path},
    );
    expect(calls, 2);
    expect(dir.path, documents.path);
    expect(dbFile(support).existsSync(), isFalse);
    expect(names(support), ['blackholecast.sqlite.lock']);
    expect(logs.single, contains('7'));
  });

  test('S12 a: no other process has the old file open: it is moved as '
      'before', () async {
    await seedUncheckpointedCommit(documents);
    final dir = await resolve(openElsewhere: (_) => {});
    expect(dir.path, support.path);
    expect(dbFile(documents).existsSync(), isFalse);
    expect(logs, isEmpty);
  });

  test('S12 a: a real process holding the old file open is found', () async {
    await seedUncheckpointedCommit(documents);
    final holder = await Process.start('sh', [
      '-c',
      'exec 3<"\$0"; echo ready; read x',
      dbFile(documents).path,
    ]);
    addTearDown(holder.kill);
    await holder.stdout.transform(const SystemEncoding().decoder).first;
    final dir = await resolve();
    expect(dir.path, documents.path);
    expect(logs.single, contains('${holder.pid}'));
    expect(dbFile(support).existsSync(), isFalse);
  }, skip: !Platform.isLinux);

  test('failure (S12 b): the support folder cannot be created: the old '
      'database is opened where it is, untouched, and the log names the OS '
      'error', () async {
    await seedUncheckpointedCommit(documents);
    final before = await hashes(documents);
    final blocker = File('${root.path}/blocker')..writeAsStringSync('x');
    final dir = await resolve(
      supportLookup: () =>
          Directory('${blocker.path}/app').create(recursive: true),
    );
    expect(dir.path, documents.path);
    expect(await hashes(documents), before);
    expect(logs, hasLength(1));
    expect(logs.single, contains(blocker.path));
    expect(logs.single, contains('errno'));
  });

  test('failure (S12 b): path_provider throws for the support folder: the old '
      'database is used', () async {
    await seedUncheckpointedCommit(documents);
    final before = await hashes(documents);
    final dir = await resolve(
      supportLookup: () => throw StateError('no support folder'),
    );
    expect(dir.path, documents.path);
    expect(await hashes(documents), before);
    expect(dbFile(support).existsSync(), isFalse);
  });

  test('failure (S12 b): Documents is a broken link: it is used as it is and '
      'no new empty database is created in the support folder', () async {
    final link = Link('${root.path}/DocsLink')
      ..createSync('${root.path}/unmounted');
    final dir = await resolve(documentsDir: Directory(link.path));
    expect(dir.path, link.path);
    expect(dbFile(support).existsSync(), isFalse);
    expect(logs.single, contains(link.path));
  });

  test(
    'failure (S12 b): Documents is unreadable: it is used as it is, no '
    'new database in the support folder',
    () async {
      dbFile(documents).writeAsStringSync('old');
      await Process.run('chmod', ['000', documents.path]);
      final dir = await resolve();
      expect(dir.path, documents.path);
      expect(dbFile(support).existsSync(), isFalse);
      expect(logs.single, contains(documents.path));
    },
    skip:
        Platform.isWindows ||
        Process.runSync('id', ['-u']).stdout.toString().trim() == '0',
  );

  test('failure (S12 b, d): the old file is not a database: the snapshot '
      'fails, the old folder is used, nothing is left in the new one and the '
      'log names the file and the error', () async {
    dbFile(documents).writeAsStringSync('this is not a database' * 100);
    final dir = await resolve();
    expect(dir.path, documents.path);
    expect(dbFile(documents).existsSync(), isTrue);
    expect(dbFile(support).existsSync(), isFalse);
    expect(names(support), ['blackholecast.sqlite.lock']);
    expect(logs, hasLength(1));
    expect(logs.single, contains('${documents.path}/blackholecast.sqlite'));
    expect(logs.single, contains('SqliteException'));
  });

  test('failure (S12 b): the folder cannot be flushed: the old database is '
      'kept and used, the new file is not left', () async {
    await seedUncheckpointedCommit(documents);
    final dir = await resolve(
      syncDirectory: (p) => throw FileSystemException('Cannot flush folder', p),
    );
    expect(dir.path, documents.path);
    // Opening the old file may checkpoint its WAL; the commit stays readable.
    expect(
      await readCommittedFlag(documents, Directory('${root.path}/f')),
      isTrue,
    );
    expect(names(support), ['blackholecast.sqlite.lock']);
    expect(logs.single, contains(support.path));
  });

  test('a staging file left by a crashed move is replaced', () async {
    await seedUncheckpointedCommit(documents);
    support.createSync(recursive: true);
    File('${dbFile(support).path}.migrating').writeAsStringSync('half');
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(
      await readCommittedFlag(support, Directory('${root.path}/c')),
      isTrue,
    );
    expect(names(support), [
      'blackholecast.sqlite',
      'blackholecast.sqlite.lock',
    ]);
  });

  test('S12 c: a second instance holding the lock makes the first wait; '
      'when it has moved the database, nothing is overwritten', () async {
    await seedUncheckpointedCommit(documents);
    support.createSync(recursive: true);
    final script = File('${root.path}/hold_lock.dart')
      ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> args) async {
  final lock = await File(args[0]).open(mode: FileMode.append);
  await lock.lock(FileLock.blockingExclusive);
  print('locked');
  await stdin.first;
  File(args[1]).writeAsStringSync('moved by the other instance');
  await lock.close();
}
''');
    final proc = await Process.start('dart', [
      script.path,
      '${dbFile(support).path}.lock',
      dbFile(support).path,
    ]);
    addTearDown(proc.kill);
    final lines = proc.stdout.transform(const SystemEncoding().decoder);
    expect(
      await lines.first.timeout(const Duration(seconds: 60)),
      contains('locked'),
    );

    var done = false;
    final result = resolve().whenComplete(() => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(done, isFalse, reason: 'waits for the lock');
    expect(dbFile(support).existsSync(), isFalse);

    proc.stdin.writeln();
    await proc.stdin.flush();
    final dir = await result.timeout(const Duration(seconds: 30));
    expect(dir.path, support.path);
    expect(dbFile(support).readAsStringSync(), 'moved by the other instance');
    expect(dbFile(documents).existsSync(), isTrue, reason: 'old left alone');
  });

  test('S12 c: simultaneous initial Drift opens resolve the location once '
      '(memoized)', () async {
    _gate = Completer<void>();
    _docs = documents;
    _support = support;
    _documentsLookups = 0;
    final options = DriftNativeOptions(
      shareAcrossIsolates: true,
      tempDirectoryPath: _tempPath,
      databaseDirectory: _lookup,
    );
    support.createSync(recursive: true);
    final one = openDeviceDatabase(native: options);
    final two = openDeviceDatabase(native: options);
    final reads = [
      one.customSelect('select 1').get(),
      two.customSelect('select 1').get(),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _gate.complete();
    try {
      await Future.wait(reads);
      expect(_documentsLookups, 1);
    } finally {
      await one.close();
      await two.close();
    }
  });

  test('memoized: a second call returns the first result without looking '
      'again', () async {
    var calls = 0;
    Future<Directory> counted() async {
      calls++;
      return documents;
    }

    final a = await linuxDeviceDatabaseDirectory(
      documents: counted,
      support: () async => support,
      log: logs.add,
    );
    final b = await linuxDeviceDatabaseDirectory(
      documents: counted,
      support: () async => support,
      log: logs.add,
    );
    expect(a.path, b.path);
    expect(calls, 1);
  });
}
