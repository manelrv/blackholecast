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
}
