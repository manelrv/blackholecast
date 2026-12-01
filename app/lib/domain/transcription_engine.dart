import 'transcript.dart';

/// How a transcription call failed.
enum TranscriptionFailure {
  /// [TranscriptionEngine.cancel] (or dispose) stopped it. Not an error: the
  /// caller asked for it.
  cancelled,

  /// The request itself is wrong (empty language, a range that is empty or
  /// negative, a language the model does not know...).
  invalidRequest,

  /// The model file is missing, truncated or not a ggml model.
  modelInvalid,

  /// The audio file is missing or could not be decoded.
  audioUnreadable,

  /// The platform cannot decode this audio format (for example Ogg Opus on an
  /// older iOS or macOS).
  audioUnsupported,

  /// The engine ran and failed.
  engineFailed,

  /// This device cannot run the engine (CPU without the instructions the
  /// native code needs, or no native library for this platform or ABI).
  unsupportedDevice,

  /// The engine is already running another chunk with this model.
  busy,

  /// The handle was disposed.
  invalidHandle,
}

class TranscriptionException implements Exception {
  const TranscriptionException(this.failure, [this.message = '']);

  final TranscriptionFailure failure;
  final String message;

  bool get isCancelled => failure == TranscriptionFailure.cancelled;

  @override
  String toString() => 'TranscriptionException(${failure.name}): $message';
}

/// A loaded model. Opaque to callers: pass it back to the engine that made it.
class TranscriptionHandle {
  const TranscriptionHandle(this.id, this.modelPath);

  final int id;
  final String modelPath;

  @override
  String toString() => 'TranscriptionHandle($id, $modelPath)';
}

/// On-device speech-to-text (S8 of `odd/tasks/on-device-transcription.md`):
/// one model loaded at a time per handle, audio transcribed in chunks so a
/// pause or a cancel loses at most the current one. The audio never leaves the
/// device (S21).
///
/// Implementations run the work off the UI isolate.
abstract interface class TranscriptionEngine {
  /// Loads the ggml model at [modelPath]. Slow (seconds): do it once per job.
  Future<TranscriptionHandle> load(String modelPath);

  /// Transcribes `[startMs, endMs)` of the audio file at [audioPath].
  ///
  /// [language] is a whisper language code ("en", "es", "ca"): never
  /// auto-detected, because a wrong guess on a music intro derails a whole
  /// episode. The returned segments are in time order with times in the whole
  /// file's timeline (absolute, not relative to [startMs]), clamped to the
  /// chunk. [onProgress] gets 0 to 1 for this chunk. [threads] overrides the
  /// engine's CPU thread count for this chunk only (null: [fullSpeedThreads]).
  ///
  /// Throws [TranscriptionException]; a [cancel] surfaces as
  /// [TranscriptionFailure.cancelled].
  Future<List<TranscriptSegment>> transcribeChunk(
    TranscriptionHandle handle, {
    required String audioPath,
    required int startMs,
    required int endMs,
    required String language,
    void Function(double progress)? onProgress,
    int? threads,
  });

  /// CPU threads a chunk uses when it is not given [threads]; a job derives
  /// its throttled thread count from it.
  int get fullSpeedThreads;

  /// Stops the chunk running on [handle], if any; its future fails with
  /// [TranscriptionFailure.cancelled]. Does nothing when idle.
  void cancel(TranscriptionHandle handle);

  /// Duration of the audio file at [audioPath], for planning chunks.
  Future<int> audioDurationMs(String audioPath);

  /// Frees the model (cancelling a running chunk first). The handle is invalid
  /// afterwards. Dispose when the job ends, and not later than app exit.
  Future<void> dispose(TranscriptionHandle handle);
}

/// Length of one chunk. Five minutes keeps the decoded audio of a chunk at
/// about 19 MB and loses at most five minutes of work to a cancel or a crash.
const transcriptionChunkMs = 5 * 60 * 1000;

/// A tail shorter than this is merged into the previous chunk: whisper does
/// worse on a few seconds of audio and the model gains nothing from the split.
const transcriptionMinTailMs = 30 * 1000;

/// Splits `[0, durationMs)` into contiguous chunks of [chunkMs]; a final piece
/// shorter than [minTailMs] joins the chunk before it. Each pair is
/// `(startMs, endMs)`.
List<(int, int)> planTranscriptionChunks(
  int durationMs, {
  int chunkMs = transcriptionChunkMs,
  int minTailMs = transcriptionMinTailMs,
}) {
  if (chunkMs <= 0) throw ArgumentError.value(chunkMs, 'chunkMs');
  if (durationMs <= 0) return const [];
  final chunks = <(int, int)>[];
  var start = 0;
  while (start < durationMs) {
    var end = start + chunkMs;
    if (end >= durationMs || durationMs - end < minTailMs) end = durationMs;
    chunks.add((start, end));
    start = end;
  }
  return chunks;
}
