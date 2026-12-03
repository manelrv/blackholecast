import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/linux_database_location.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late Directory documents;
  late Directory support;
  late List<String> logs;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('linux_db_location');
    documents = Directory('${root.path}/Documents')..createSync();
    // Not created: the move creates it.
    support = Directory('${root.path}/share/blackholecast');
    logs = [];
  });
  tearDown(() => root.delete(recursive: true));

  File old(String suffix) =>
      File('${documents.path}/blackholecast.sqlite$suffix');
  File fresh(String suffix) =>
      File('${support.path}/blackholecast.sqlite$suffix');

  Future<Directory> resolve({
    Future<File> Function(File from, String to)? rename,
    Directory? supportDir,
  }) => linuxDeviceDatabaseDirectory(
    documents: () async => documents,
    support: () async => supportDir ?? support,
    rename: rename,
    log: logs.add,
  );

  const suffixes = ['', '-wal', '-shm', '-journal'];

  test('old only: the file with its -wal, -shm and -journal moves to the '
      'support folder and nothing stays behind', () async {
    for (final s in suffixes) {
      old(s).writeAsStringSync('data$s');
    }
    final dir = await resolve();
    expect(dir.path, support.path);
    for (final s in suffixes) {
      expect(fresh(s).readAsStringSync(), 'data$s', reason: s);
      expect(old(s).existsSync(), isFalse, reason: s);
    }
    expect(logs, isEmpty);
  });

  test('old only: without sidecars only the main file moves', () async {
    old('').writeAsStringSync('main');
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(fresh('').readAsStringSync(), 'main');
    for (final s in suffixes.skip(1)) {
      expect(fresh(s).existsSync(), isFalse, reason: s);
    }
    expect(old('').existsSync(), isFalse);
  });

  test('old only: a real database is readable at the new place', () async {
    final db = AppDatabase(NativeDatabase(old('')));
    await DriftPlaybackSettingsRepository(db).setNotifyNewEpisodes(true);
    await db.close();

    final dir = await resolve();
    final moved = AppDatabase(
      NativeDatabase(File('${dir.path}/blackholecast.sqlite')),
    );
    addTearDown(moved.close);
    expect(
      (await DriftPlaybackSettingsRepository(
        moved,
      ).watch().first).notifyNewEpisodes,
      isTrue,
    );
    expect(old('').existsSync(), isFalse);
  });

  test('rename not possible (another filesystem): copied, verified, then '
      'the old files are deleted', () async {
    for (final s in suffixes) {
      old(s).writeAsStringSync('data$s');
    }
    final dir = await resolve(
      // Only a move between folders fails; the staged copies sit in the
      // target folder and rename normally.
      rename: (from, to) => from.path.endsWith('.migrating')
          ? from.rename(to)
          : throw const FileSystemException('cross-device'),
    );
    expect(dir.path, support.path);
    for (final s in suffixes) {
      expect(fresh(s).readAsStringSync(), 'data$s', reason: s);
      expect(old(s).existsSync(), isFalse, reason: s);
    }
    expect(
      support.listSync().map((e) => e.path.split('/').last).toList()..sort(),
      [
        'blackholecast.sqlite',
        'blackholecast.sqlite-journal',
        'blackholecast.sqlite-shm',
        'blackholecast.sqlite-wal',
      ],
      reason: 'no staging file is left',
    );
  });

  test('new only: untouched, and used', () async {
    support.createSync(recursive: true);
    fresh('').writeAsStringSync('new');
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(fresh('').readAsStringSync(), 'new');
  });

  test('both: the new one is used and neither file is touched', () async {
    support.createSync(recursive: true);
    fresh('').writeAsStringSync('new');
    old('').writeAsStringSync('old');
    old('-wal').writeAsStringSync('oldwal');
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(fresh('').readAsStringSync(), 'new');
    expect(fresh('-wal').existsSync(), isFalse);
    expect(old('').readAsStringSync(), 'old');
    expect(old('-wal').readAsStringSync(), 'oldwal');
  });

  test('nothing: a fresh database in the support folder, nothing created '
      'by the check', () async {
    final dir = await resolve();
    expect(dir.path, support.path);
    expect(documents.listSync(), isEmpty);
  });

  test('failure (the support folder cannot be created): the old files stay '
      'and the old folder is used', () async {
    for (final s in suffixes) {
      old(s).writeAsStringSync('data$s');
    }
    // A file where the folder should go.
    final blocker = File('${root.path}/blocker')..writeAsStringSync('x');
    final dir = await resolve(supportDir: Directory('${blocker.path}/app'));
    expect(dir.path, documents.path);
    for (final s in suffixes) {
      expect(old(s).readAsStringSync(), 'data$s', reason: s);
    }
    expect(logs, hasLength(1));
  });

  test('a rename that fails halfway is rolled back, then the copy takes '
      'over and the result is the same', () async {
    for (final s in suffixes) {
      old(s).writeAsStringSync('data$s');
    }
    var calls = 0;
    final dir = await resolve(
      rename: (from, to) {
        // The two renames before the failing one are real.
        if (++calls == 3) throw const FileSystemException('disk error');
        return from.rename(to);
      },
    );
    expect(dir.path, support.path);
    for (final s in suffixes) {
      expect(fresh(s).readAsStringSync(), 'data$s', reason: s);
      expect(old(s).existsSync(), isFalse, reason: s);
    }
    expect(logs, isEmpty);
  });

  test('failure while copying: the old files stay, the partial copies go, '
      'the old folder is used', () async {
    for (final s in suffixes) {
      old(s).writeAsStringSync('data$s');
    }
    var renames = 0;
    final dir = await resolve(
      rename: (from, to) {
        // Direct moves fail (cross-device); the staged copies are renamed
        // into place by the same function, and the third of those fails.
        if (!from.path.endsWith('.migrating')) {
          throw const FileSystemException('cross-device');
        }
        if (++renames == 3) throw const FileSystemException('disk error');
        return from.rename(to);
      },
    );
    expect(dir.path, documents.path);
    for (final s in suffixes) {
      expect(old(s).readAsStringSync(), 'data$s', reason: s);
    }
    expect(support.listSync(), isEmpty);
    expect(logs, hasLength(1));
  });
}
