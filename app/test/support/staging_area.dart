import 'dart:io';

import 'package:blackholecast/data/local_files/incoming_audio_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// A scratch `incoming_audio` folder inside a fresh temp directory, and the
/// guard rooted at it: what native's cache folder is in production.
class StagingArea {
  StagingArea._(this._root, this.dir);

  factory StagingArea.create() {
    final root = Directory.systemTemp.createTempSync('bhc_staging');
    addTearDown(() => root.deleteSync(recursive: true));
    final dir = Directory('${root.path}/incoming_audio')..createSync();
    return StagingArea._(root, dir);
  }

  final Directory _root;

  /// The folder native stages files in.
  final Directory dir;

  /// A folder outside it, in the same temp root.
  Directory get outside =>
      Directory('${_root.path}/elsewhere')..createSync(recursive: true);

  IncomingAudioGuard get guard => IncomingAudioGuard(() async => dir.path);

  File file(String name, [List<int> bytes = const [1]]) =>
      File('${dir.path}/$name')..writeAsBytesSync(bytes);
}
