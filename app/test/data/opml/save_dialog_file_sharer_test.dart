import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:blackholecast/data/opml/platform_opml_files.dart';
import 'package:blackholecast/state/providers.dart';

void main() {
  group('SaveDialogFileSharer', () {
    test('opens the save dialog with the file name and the bytes', () async {
      String? name;
      List<int>? saved;
      String? mime;
      final sharer = SaveDialogFileSharer(
        saveFile:
            ({required fileName, required bytes, required mimeType}) async {
              name = fileName;
              saved = bytes;
              mime = mimeType;
              return Uri.file('/tmp/$fileName');
            },
      );

      await sharer.shareFile(
        fileName: 'a.opml',
        bytes: [1, 2, 3],
        mimeType: 'text/x-opml',
      );

      expect(name, 'a.opml');
      expect(saved, Uint8List.fromList([1, 2, 3]));
      expect(mime, 'text/x-opml');
    });

    test('cancelling the dialog completes without error', () async {
      var calls = 0;
      final sharer = SaveDialogFileSharer(
        saveFile:
            ({required fileName, required bytes, required mimeType}) async {
              calls++;
              return null;
            },
      );

      await sharer.shareFile(
        fileName: 'a.opml',
        bytes: [1],
        mimeType: 'text/x-opml',
      );

      expect(calls, 1);
    });

    test('a failing dialog throws so the flow shows its failure', () {
      final sharer = SaveDialogFileSharer(
        saveFile: ({required fileName, required bytes, required mimeType}) =>
            throw StateError('disk full'),
      );

      expect(
        sharer.shareFile(fileName: 'a', bytes: [1], mimeType: 'text/plain'),
        throwsStateError,
      );
    });
  });

  group('fileSharerFor', () {
    test('desktop platforms save with the system dialog', () {
      for (final p in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(fileSharerFor(p), isA<SaveDialogFileSharer>(), reason: '$p');
      }
    });

    test('iOS and Android keep the share sheet', () {
      for (final p in [TargetPlatform.iOS, TargetPlatform.android]) {
        expect(fileSharerFor(p), isA<SharePlusFileSharer>(), reason: '$p');
      }
    });

    test('fileSharerProvider follows the target platform', () {
      for (final (platform, matcher) in [
        (TargetPlatform.macOS, isA<SaveDialogFileSharer>()),
        (TargetPlatform.windows, isA<SaveDialogFileSharer>()),
        (TargetPlatform.linux, isA<SaveDialogFileSharer>()),
        (TargetPlatform.iOS, isA<SharePlusFileSharer>()),
        (TargetPlatform.android, isA<SharePlusFileSharer>()),
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        try {
          final c = ProviderContainer();
          expect(c.read(fileSharerProvider), matcher, reason: '$platform');
          c.dispose();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }
    });
  });
}
