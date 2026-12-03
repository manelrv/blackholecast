import 'dart:io';

import 'package:blackholecast/data/app_storage.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

const _local = r'C:\Users\ana\AppData\Local\com.blackholecast\BlackholeCast';
const _roaming =
    r'C:\Users\ana\AppData\Roaming\com.blackholecast\BlackholeCast';

void main() {
  group('appDataDirectory', () {
    test('Windows: the OS local app data folder (path_provider cache path), '
        'never the Roaming support one', () async {
      final dir = await appDataDirectory(
        platform: TargetPlatform.windows,
        support: () async => Directory(_roaming),
        cache: () async => Directory(_local),
      );
      expect(dir.path, _local);
    });

    test('every other platform keeps the application support folder', () async {
      for (final p in TargetPlatform.values) {
        if (p == TargetPlatform.windows) continue;
        final dir = await appDataDirectory(
          platform: p,
          support: () async => Directory('/home/ana/.local/share/app'),
          cache: () async => Directory('/home/ana/.cache/app'),
        );
        expect(dir.path, '/home/ana/.local/share/app', reason: '$p');
      }
    });
  });
}
