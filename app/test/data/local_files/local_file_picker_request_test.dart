import 'package:blackholecast/data/local_files/system_local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android shows every file, so no accepted file is hidden', () {
    final request = localFilePickerRequest(
      TargetPlatform.android,
      localFileExtensions,
    );
    expect(request.type, FileType.any);
    expect(request.extensions, isNull);
  });

  test('the other platforms filter by the shared list of extensions', () {
    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      final request = localFilePickerRequest(platform, localFileExtensions);
      expect(request.type, FileType.custom);
      expect(request.extensions, localFileExtensions);
    }
  });

  group('the folder the picker opens in', () {
    const folder = '/Users/me/Music/podcasts';

    test('is the remembered one on macOS, Windows and Linux', () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        final request = localFilePickerRequest(
          platform,
          localFileExtensions,
          folder: folder,
          folderExists: (_) => true,
        );
        expect(request.initialDirectory, folder, reason: '$platform');
      }
    });

    test('is not asked for on Android and iOS', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        final request = localFilePickerRequest(
          platform,
          localFileExtensions,
          folder: folder,
          folderExists: (_) => true,
        );
        expect(request.initialDirectory, isNull, reason: '$platform');
      }
    });

    test('is left to the system when the folder is gone or never stored', () {
      expect(
        localFilePickerRequest(
          TargetPlatform.macOS,
          localFileExtensions,
          folder: folder,
          folderExists: (_) => false,
        ).initialDirectory,
        isNull,
      );
      expect(
        localFilePickerRequest(
          TargetPlatform.macOS,
          localFileExtensions,
        ).initialDirectory,
        isNull,
      );
    });

    test('the type and extensions do not change with it', () {
      final request = localFilePickerRequest(
        TargetPlatform.windows,
        localFileExtensions,
        folder: folder,
        folderExists: (_) => true,
      );
      expect(request.type, FileType.custom);
      expect(request.extensions, localFileExtensions);
    });
  });
}
