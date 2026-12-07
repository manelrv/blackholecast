import 'dart:async';
import 'dart:typed_data';

import 'package:blackholecast/domain/data_export.dart';

/// Export double: finishes when [complete] or [fail] is called, so a test can
/// look at the progress dialog first.
class FakeDataExporter implements DataExporter {
  final _done = Completer<DataExport>();
  int calls = 0;
  void Function(DataExportProgress)? _progress;

  void progress(int done, int total) =>
      _progress?.call(DataExportProgress(done, total));

  void complete([
    List<int> bytes = const [80, 75, 5, 6],
    List<GuidRedaction> redactions = const [],
  ]) => _done.complete(
    DataExport(
      fileName: 'blackholecast-export-2026-12-07.zip',
      bytes: Uint8List.fromList(bytes),
      redactions: redactions,
    ),
  );

  void fail() => _done.completeError(StateError('boom'));

  @override
  Future<DataExport> export({void Function(DataExportProgress)? onProgress}) {
    calls++;
    _progress = onProgress;
    return _done.future;
  }
}
