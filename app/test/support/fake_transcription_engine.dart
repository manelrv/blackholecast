import 'dart:async';

import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcription_engine.dart';

/// One call to [FakeTranscriptionEngine.transcribeChunk].
class FakeChunkCall {
  FakeChunkCall(
    this.handle,
    this.audioPath,
    this.startMs,
    this.endMs,
    this.language, [
    this.threads,
  ]);

  final TranscriptionHandle handle;
  final String audioPath;
  final int startMs;
  final int endMs;
  final String language;

  /// The per-chunk thread override; null: none.
  final int? threads;

  @override
  String toString() => 'chunk($audioPath, $startMs..$endMs, $language)';
}

/// In-memory [TranscriptionEngine]: no native code, no model, no audio.
///
/// By default a chunk answers one segment spanning it, with the text
/// `"text <start>-<end>"`, after reporting progress 0, 0.5 and 1. Tests script
/// it with [segmentsFor], make a chunk wait with [gate] (to test cancel and
/// pause), or make calls fail with [loadError] / [chunkError].
class FakeTranscriptionEngine implements TranscriptionEngine {
  @override
  int fullSpeedThreads = 4;

  /// Duration [audioDurationMs] answers.
  int durationMs = 20 * 60 * 1000;

  /// Duration of specific files, over [durationMs].
  final durationByPath = <String, int>{};

  /// Files whose [audioDurationMs] fails with `audioUnreadable`.
  final unreadable = <String>{};

  /// Called with every progress value a chunk reports, before the callback
  /// (a test moves its clock here to make a chunk take time).
  void Function(double progress)? onChunkProgress;

  /// When set, [load] throws it.
  TranscriptionException? loadError;

  /// When set, [transcribeChunk] throws it (after waiting for [gate]).
  TranscriptionException? chunkError;

  /// How many calls [chunkError] fails before it clears itself; null: always.
  int? chunkErrorTimes;

  /// Segments of a chunk; null uses the default one.
  List<TranscriptSegment> Function(FakeChunkCall call)? segmentsFor;

  /// When set, every chunk waits for it to complete before it answers. A
  /// [cancel] while waiting ends the chunk with [TranscriptionFailure.cancelled].
  Completer<void>? gate;

  final loads = <String>[];
  final chunks = <FakeChunkCall>[];
  final cancelled = <TranscriptionHandle>[];
  final disposed = <TranscriptionHandle>[];

  var _nextId = 1;
  final _live = <int>{};
  final _cancelling = <int, Completer<void>>{};

  /// Handles loaded and not yet disposed.
  int get liveHandles => _live.length;

  @override
  Future<TranscriptionHandle> load(String modelPath) async {
    loads.add(modelPath);
    final error = loadError;
    if (error != null) throw error;
    final id = _nextId++;
    _live.add(id);
    return TranscriptionHandle(id, modelPath);
  }

  @override
  Future<List<TranscriptSegment>> transcribeChunk(
    TranscriptionHandle handle, {
    required String audioPath,
    required int startMs,
    required int endMs,
    required String language,
    void Function(double progress)? onProgress,
    int? threads,
  }) async {
    if (!_live.contains(handle.id)) {
      throw const TranscriptionException(TranscriptionFailure.invalidHandle);
    }
    if (startMs < 0 || endMs <= startMs || language.isEmpty) {
      throw const TranscriptionException(TranscriptionFailure.invalidRequest);
    }
    if (_cancelling.containsKey(handle.id)) {
      throw const TranscriptionException(TranscriptionFailure.busy);
    }
    final call = FakeChunkCall(
      handle,
      audioPath,
      startMs,
      endMs,
      language,
      threads,
    );
    chunks.add(call);
    final cancel = Completer<void>();
    _cancelling[handle.id] = cancel;
    try {
      void report(double p) {
        onChunkProgress?.call(p);
        onProgress?.call(p);
      }

      report(0);
      final wait = gate;
      if (wait != null) {
        await Future.any([wait.future, cancel.future]);
      }
      if (cancel.isCompleted) {
        throw const TranscriptionException(TranscriptionFailure.cancelled);
      }
      report(0.5);
      final error = chunkError;
      if (error != null) {
        final times = chunkErrorTimes;
        if (times != null) {
          chunkErrorTimes = times - 1;
          if (times <= 1) chunkError = null;
        }
        throw error;
      }
      report(1);
      final script = segmentsFor;
      return script != null
          ? script(call)
          : [
              TranscriptSegment(
                start: Duration(milliseconds: startMs),
                end: Duration(milliseconds: endMs),
                text: 'text $startMs-$endMs',
              ),
            ];
    } finally {
      _cancelling.remove(handle.id);
    }
  }

  @override
  void cancel(TranscriptionHandle handle) {
    final pending = _cancelling[handle.id];
    if (pending == null) return;
    cancelled.add(handle);
    if (!pending.isCompleted) pending.complete();
  }

  @override
  Future<int> audioDurationMs(String audioPath) async {
    if (unreadable.contains(audioPath)) {
      throw const TranscriptionException(TranscriptionFailure.audioUnreadable);
    }
    return durationByPath[audioPath] ?? durationMs;
  }

  @override
  Future<void> dispose(TranscriptionHandle handle) async {
    cancel(handle);
    if (_live.remove(handle.id)) disposed.add(handle);
  }
}
