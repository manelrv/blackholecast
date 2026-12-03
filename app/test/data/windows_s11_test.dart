import 'dart:io';

import 'package:blackholecast/data/app_storage.dart';
import 'package:blackholecast/data/downloads/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// S11 (2) / S12: Windows files never land in Roaming, whatever the
/// environment variables say (they are not read at all).
void main() {
  const roaming = r'C:\Users\ana\AppData\Roaming';
  const local = r'C:\Users\ana\AppData\Local';

  test('Windows downloads never go to Roaming, with or without '
      'environment variables', () async {
    final location = await downloadsLocationFor(
      TargetPlatform.windows,
      appData: () => appDataDirectory(
        platform: TargetPlatform.windows,
        support: () async => Directory('$roaming\\Co\\App'),
        cache: () async => Directory('$local\\Co\\App'),
      ),
    );
    expect(location.$2, isNot(startsWith(roaming)));
    expect(location.$2, '$local\\Co\\App\\downloads');
  });

  test('Windows resolves the OS folder even when it is not under the '
      'APPDATA variable (redirected or unrelated)', () async {
    for (final cache in [r'D:\Local\Co\App', r'D:\RoamingBackup\Co\App']) {
      final location = await downloadsLocationFor(
        TargetPlatform.windows,
        appData: () => appDataDirectory(
          platform: TargetPlatform.windows,
          support: () async => Directory(r'D:\Roaming\Co\App'),
          cache: () async => Directory(cache),
        ),
      );
      expect(location.$2, '$cache\\downloads');
    }
  });
}
