import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('coverCacheRepoFor', () {
    test('Linux and Windows keep the cache index in a JSON file: sqflite has '
        'no implementation there', () {
      for (final p in [TargetPlatform.linux, TargetPlatform.windows]) {
        final repo = coverCacheRepoFor(p);
        expect(repo, isA<JsonCacheInfoRepository>(), reason: '$p');
        expect(
          (repo! as JsonCacheInfoRepository).databaseName,
          'coverThumbnails',
        );
      }
    });

    test('Android, iOS, macOS and Fuchsia keep the package default (sqflite '
        'on the three first), unchanged', () {
      for (final p in [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.fuchsia,
      ]) {
        expect(coverCacheRepoFor(p), isNull, reason: '$p');
      }
    });
  });
}
