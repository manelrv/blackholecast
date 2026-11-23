import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

void main() {
  late Directory dir;
  late AppDatabase db;
  late DriftDownloadManager manager;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chapter_sweep');
    db = AppDatabase(NativeDatabase.memory());
    manager = DriftDownloadManager(
      db,
      FakeDownloader(dir.path),
      FakePlaybackSettingsRepository(),
      userAgent: 'BlackholeCast/test',
    );
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  test('startup leaves unowned files in companions untouched', () async {
    final file = File('${dir.path}/companions/notes.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('not a companion');
    final hash = sha256.convert(file.readAsBytesSync());
    await manager.start();
    expect(file.existsSync(), isTrue);
    expect(sha256.convert(file.readAsBytesSync()), hash);
  });

  test(
    'startup only removes names that look like our own companions',
    () async {
      final key = 'a' * 32;
      final mine = File('${dir.path}/companions/$key.chapters.json')
        ..createSync(recursive: true);
      final temp = File('${mine.path}.tmp')..createSync();
      final otherKind = File('${dir.path}/companions/$key.other.json')
        ..createSync();
      final folder = Directory('${dir.path}/companions/$key.chapters.json.d')
        ..createSync();
      final inner = File('${folder.path}/$key.chapters.json')..createSync();
      await manager.start();
      expect(mine.existsSync(), isFalse, reason: 'orphan of ours');
      expect(temp.existsSync(), isFalse, reason: 'unfinished write of ours');
      expect(otherKind.existsSync(), isTrue);
      expect(inner.existsSync(), isTrue, reason: 'never recurses');
    },
  );

  test('startup never follows or removes links', () async {
    final outside = File('${dir.path}/outside.txt')..writeAsStringSync('keep');
    final key = 'b' * 32;
    Directory('${dir.path}/companions').createSync(recursive: true);
    final link = Link('${dir.path}/companions/$key.chapters.json')
      ..createSync(outside.path);
    await manager.start();
    expect(outside.readAsStringSync(), 'keep');
    expect(link.existsSync(), isTrue);
    expect(FileSystemEntity.isLinkSync(link.path), isTrue);
  });
}
