import 'dart:async';

import 'package:blackholecast/domain/transcription_model.dart';

/// In-memory [ModelManager] for widget tests: the test sets statuses with
/// [set] and reads the calls the UI made.
class FakeModelManager implements ModelManager {
  final _statuses = <TranscriptionModelId, ModelStatus>{
    for (final m in transcriptionModels) m.id: const ModelStatus.absent(),
  };
  final _changes = StreamController<void>.broadcast();

  final downloads = <TranscriptionModelId>[];
  final cancels = <TranscriptionModelId>[];
  final deletes = <TranscriptionModelId>[];

  /// What [pathOf] answers (a ready model's file); absent means not ready.
  final paths = <TranscriptionModelId, String>{};

  void set(TranscriptionModelId id, ModelStatus status) {
    _statuses[id] = status;
    _changes.add(null);
  }

  Map<TranscriptionModelId, ModelStatus> get _snapshot =>
      Map.unmodifiable(_statuses);

  @override
  Stream<Map<TranscriptionModelId, ModelStatus>> watch() async* {
    yield _snapshot;
    await for (final _ in _changes.stream) {
      yield _snapshot;
    }
  }

  @override
  ModelStatus status(TranscriptionModelId id) => _statuses[id]!;

  @override
  Future<void> start() async {}

  @override
  Future<void> download(TranscriptionModelId id) async => downloads.add(id);

  @override
  Future<void> cancel(TranscriptionModelId id) async => cancels.add(id);

  @override
  Future<void> delete(TranscriptionModelId id) async {
    deletes.add(id);
    set(id, const ModelStatus.absent());
  }

  @override
  String? pathOf(TranscriptionModelId id) => paths[id];
}

/// In-memory [TranscriptionModelPreferences].
class FakeTranscriptionModelPreferences
    implements TranscriptionModelPreferences {
  FakeTranscriptionModelPreferences([
    this.value = TranscriptionModelId.standard,
  ]);

  TranscriptionModelId value;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<TranscriptionModelId> watchDefault() async* {
    yield value;
    await for (final _ in _changes.stream) {
      yield value;
    }
  }

  @override
  Future<void> setDefault(TranscriptionModelId id) async {
    value = id;
    _changes.add(null);
  }
}
