/// Why a call failed (mirrors the BHC_ERR_* codes of the C API).
enum WhisperErrorCode {
  cancelled,
  argument,
  model,
  decode,
  unsupportedFormat,
  engine,
  cpuUnsupported,
  busy,

  /// The handle was disposed (or never issued): it never reaches another engine.
  invalidHandle,

  /// The native library is not part of this build (unsupported platform or ABI).
  unavailable,
}

class WhisperException implements Exception {
  const WhisperException(this.code, this.message);

  final WhisperErrorCode code;
  final String message;

  @override
  String toString() => 'WhisperException(${code.name}): $message';
}

/// A segment as whisper.cpp returns it: times in milliseconds relative to the
/// start of the transcribed chunk.
class RawSegment {
  const RawSegment({
    required this.t0Ms,
    required this.t1Ms,
    required this.text,
    this.noSpeechProbability = 0,
  });

  final int t0Ms;
  final int t1Ms;
  final String text;
  final double noSpeechProbability;

  @override
  String toString() => 'RawSegment($t0Ms-$t1Ms, $text)';
}

/// The blocking native calls, made asynchronous: each one runs on a worker
/// isolate (and a native thread of its own), never on the caller's isolate.
abstract interface class WhisperBackend {
  /// Loads a ggml model file and returns an opaque handle. [useGpu] selects
  /// Metal on iOS and macOS and is ignored on Android.
  Future<int> load(String modelPath, {bool useGpu = true});

  /// Frees the model. Cancels a running [transcribe] first and waits for it.
  Future<void> dispose(int handle);

  /// Decodes [startMs, endMs) of [audioPath] to 16 kHz mono PCM and transcribes
  /// it. Segment times are relative to [startMs]. [onProgress] gets 0-100.
  /// [vadModelPath] enables voice activity detection with that Silero model;
  /// a path that cannot be opened is an error, never silently ignored.
  Future<List<RawSegment>> transcribe(
    int handle, {
    required String audioPath,
    required int startMs,
    required int endMs,
    required String language,
    int threads = 0,
    String? vadModelPath,
    void Function(int percent)? onProgress,
  });

  /// Aborts the [transcribe] running on [handle]; it completes with
  /// [WhisperErrorCode.cancelled]. Does nothing when none is running.
  void cancel(int handle);

  /// Duration of the first audio track.
  Future<int> audioDurationMs(String audioPath);
}
