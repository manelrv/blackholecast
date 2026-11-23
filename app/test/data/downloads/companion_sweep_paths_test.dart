import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

void main() {
  final feed = Uri.parse('https://feed.test/rss');
  final name = companionFileName(feed, 'one', CompanionKind.chapters);
  late Directory root;
  late DriftDownloadManager manager;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('sweep_probe');
    final db = AppDatabase(NativeDatabase.memory());
    manager = DriftDownloadManager(
      db,
      FakeDownloader('${root.path}/audio'),
      FakePlaybackSettingsRepository(),
      userAgent: 'BlackholeCast/test',
    );
    addTearDown(() async {
      await manager.dispose();
      await db.close();
      await root.delete(recursive: true);
    });
  });

  test('startup does not sweep through a linked companion directory', () async {
    final foreign = Directory('${root.path}/foreign')..createSync();
    final file = File('${foreign.path}/$name')..writeAsStringSync('unowned');
    final before = sha256.convert(file.readAsBytesSync());
    Directory('${root.path}/audio').createSync();
    final link = Link('${root.path}/audio/companions')
      ..createSync(foreign.path);
    await manager.start();
    expect(link.existsSync(), isTrue);
    expect(file.existsSync(), isTrue);
    expect(sha256.convert(file.readAsBytesSync()), before);
  });

  test(
    'sweep matches generated companion names, not audio or near matches',
    () async {
      final path = '${root.path}/audio/companions';
      Directory(path).createSync(recursive: true);
      final audio = newDownloadFileName(
        feed,
        'one',
        Uri.parse('https://a.test/one.mp3'),
        null,
      );
      final upper = companionFileName(
        feed,
        'different',
        CompanionKind.chapters,
      ).toUpperCase();
      final other = [audio, '$name\n', '$name.tmp.tmp', upper];
      final hashes = {
        for (final n in other)
          n: sha256.convert(
            (File('$path/$n')..writeAsStringSync(n)).readAsBytesSync(),
          ),
      };
      final orphan = File('$path/$name')..writeAsStringSync('orphan');
      final temp = File('$path/$name.tmp')..writeAsStringSync('orphan tmp');
      await manager.start();
      expect(orphan.existsSync(), isFalse);
      expect(temp.existsSync(), isFalse);
      for (final n in other) {
        expect(sha256.convert(File('$path/$n').readAsBytesSync()), hashes[n]);
      }
    },
  );
}
