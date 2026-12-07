import 'dart:async';

import 'package:blackholecast/domain/data_import.dart';

/// Import double: finishes when [complete] or [fail] is called, so a test can
/// look at the progress dialog first.
class FakeDataImporter implements DataImporter {
  final _done = Completer<DataImportSummary>();
  final archives = <List<int>>[];
  void Function(DataImportStage)? _stage;

  void stage(DataImportStage stage) => _stage?.call(stage);

  void complete(DataImportSummary summary) => _done.complete(summary);

  void fail(Object error) => _done.completeError(error);

  @override
  Future<DataImportSummary> import(
    List<int> archive, {
    void Function(DataImportStage)? onStage,
  }) {
    archives.add(archive);
    _stage = onStage;
    return _done.future;
  }
}

/// Picker double: answers [bytes] (null = the user cancelled), or throws
/// [error].
class FakeDataArchivePicker implements DataArchivePicker {
  FakeDataArchivePicker({this.bytes, this.error});

  List<int>? bytes;
  Object? error;
  int calls = 0;

  @override
  Future<List<int>?> pickArchive() async {
    calls++;
    if (error != null) throw error!;
    return bytes;
  }
}
