import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:blackholecast/data/downloads/background_downloader.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows: downloads go under the local app data folder, given as '
      'an absolute path from the root', () async {
    final (base, dir) = await downloadsLocationFor(
      TargetPlatform.windows,
      appData: () async => Directory(r'C:\Users\ana\AppData\Local\Co\App'),
    );
    expect(base, BaseDirectory.root);
    expect(dir, r'C:\Users\ana\AppData\Local\Co\App\downloads');
  });

  test('Windows: a UNC local app data folder cannot be given from the root '
      '(the dependency strips the leading backslashes of a task directory), '
      'so downloads stay in the application support folder', () async {
    final (base, dir) = await downloadsLocationFor(
      TargetPlatform.windows,
      appData: () async => Directory(r'\\filehost\share\Local\Co\App'),
    );
    expect(base, BaseDirectory.applicationSupport);
    expect(dir, 'downloads');
    // What would have happened with the UNC path from the root:
    final lost = DownloadTask(
      url: 'https://localhost/',
      filename: 'probe',
      directory: r'\\filehost\share\Local\Co\App\downloads',
      baseDirectory: BaseDirectory.root,
    );
    expect(lost.directory, isNot(startsWith(r'\\')));
  });

  test('every other platform keeps downloads/ in the application support '
      'folder', () async {
    for (final p in TargetPlatform.values) {
      if (p == TargetPlatform.windows) continue;
      final (base, dir) = await downloadsLocationFor(
        p,
        appData: () async => throw StateError('not used'),
      );
      expect(base, BaseDirectory.applicationSupport, reason: '$p');
      expect(dir, 'downloads', reason: '$p');
    }
  });
}
