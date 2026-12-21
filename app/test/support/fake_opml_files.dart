import 'package:blackholecast/domain/opml_files.dart';

/// Picker double: returns [bytes] (null = the user cancels), or throws
/// [error].
class FakeOpmlFilePicker implements OpmlFilePicker {
  FakeOpmlFilePicker({this.bytes, this.error});

  List<int>? bytes;
  Object? error;
  int calls = 0;

  @override
  Future<List<int>?> pickFile() async {
    calls++;
    final failure = error;
    if (failure != null) throw failure;
    return bytes;
  }
}

class SharedFile {
  SharedFile(this.fileName, this.bytes, this.mimeType, this.origin);
  final String fileName;
  final List<int> bytes;
  final String mimeType;
  final ShareOrigin? origin;
}

/// Share sheet double: records what would be shared.
class FakeFileSharer implements FileSharer {
  final shared = <SharedFile>[];
  final texts = <String>[];
  Object? error;

  @override
  Future<void> shareFile({
    required String fileName,
    required List<int> bytes,
    required String mimeType,
    ShareOrigin? origin,
  }) async {
    final failure = error;
    if (failure != null) throw failure;
    shared.add(SharedFile(fileName, bytes, mimeType, origin));
  }

  @override
  Future<void> shareText(String text, {ShareOrigin? origin}) async {
    final failure = error;
    if (failure != null) throw failure;
    texts.add(text);
  }
}
