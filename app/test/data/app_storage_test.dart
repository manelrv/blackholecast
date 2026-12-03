import 'dart:io';

import 'package:blackholecast/data/app_storage.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

const _roaming = r'C:\Users\ana\AppData\Roaming';
const _local = r'C:\Users\ana\AppData\Local';
const _env = {'APPDATA': _roaming, 'LOCALAPPDATA': _local};

Future<Directory> _support() async =>
    Directory(r'C:\Users\ana\AppData\Roaming\com.blackholecast\BlackholeCast');

void main() {
  group('appDataDirectory', () {
    test('Windows: the local app data folder, with the same app subfolders '
        'path_provider uses', () async {
      final dir = await appDataDirectory(
        platform: TargetPlatform.windows,
        support: _support,
        environment: _env,
      );
      expect(
        dir.path,
        r'C:\Users\ana\AppData\Local\com.blackholecast\BlackholeCast',
      );
    });

    test('Windows: the match of the Roaming prefix ignores case', () async {
      final dir = await appDataDirectory(
        platform: TargetPlatform.windows,
        support: () async => Directory(r'c:\users\ana\appdata\roaming\Co\App'),
        environment: _env,
      );
      expect(dir.path, r'C:\Users\ana\AppData\Local\Co\App');
    });

    test('Windows: without the variables, or when the support folder is not '
        'under Roaming, the folder path_provider gave is kept', () async {
      for (final env in <Map<String, String>>[
        const {},
        const {'APPDATA': _roaming},
        const {'APPDATA': r'D:\Other', 'LOCALAPPDATA': _local},
      ]) {
        final dir = await appDataDirectory(
          platform: TargetPlatform.windows,
          support: _support,
          environment: env,
        );
        expect(
          dir.path,
          r'C:\Users\ana\AppData\Roaming\com.blackholecast\BlackholeCast',
          reason: '$env',
        );
      }
    });

    test('every other platform keeps the application support folder', () async {
      for (final p in TargetPlatform.values) {
        if (p == TargetPlatform.windows) continue;
        final dir = await appDataDirectory(
          platform: p,
          support: () async => Directory('/home/ana/.local/share/app'),
          environment: _env,
        );
        expect(dir.path, '/home/ana/.local/share/app', reason: '$p');
      }
    });
  });
}
