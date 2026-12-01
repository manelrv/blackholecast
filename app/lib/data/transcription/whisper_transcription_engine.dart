import 'dart:io' show Platform;
import 'dart:math' show min;

import 'package:whisper_engine/whisper_engine.dart';

import '../../domain/transcript.dart';
import '../../domain/transcription_engine.dart';

/// [TranscriptionEngine] over the `whisper_engine` plugin (whisper.cpp with
/// platform audio decoders; see docs/architecture.md, "On-device
/// transcription"). The native calls run on worker isolates, so the UI isolate
/// is never blocked.
class WhisperTranscriptionEngine implements TranscriptionEngine {
  WhisperTranscriptionEngine({
    WhisperBackend? backend,
    this.threads = 0,
    this.useGpu = true,
    this.vadModelPath,
  }) : _backend = backend ?? const NativeWhisperBackend();

  final WhisperBackend _backend;

  /// CPU threads; 0 picks min(4, cores).
  final int threads;

  @override
  int get fullSpeedThreads =>
      threads > 0 ? threads : min(4, Platform.numberOfProcessors);

  /// Metal on iOS and macOS (ignored on Android).
  final bool useGpu;

  /// Silero VAD model to skip non-speech audio. Null (the default) turns VAD
  /// off; a path that cannot be opened makes every chunk fail, never silently
  /// run without it.
  final String? vadModelPath;

  final _states = <int, _HandleState>{};

  @override
  Future<TranscriptionHandle> load(String modelPath) async {
    if (modelPath.trim().isEmpty) {
      throw const TranscriptionException(
        TranscriptionFailure.invalidRequest,
        'model path is empty',
      );
    }
    final int id;
    try {
      id = await _backend.load(modelPath, useGpu: useGpu);
    } on WhisperException catch (e) {
      throw _map(e);
    }
    _states[id] = _HandleState();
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
    final state = _stateOf(handle);
    if (audioPath.isEmpty) {
      throw const TranscriptionException(
        TranscriptionFailure.invalidRequest,
        'audio path is empty',
      );
    }
    if (language.trim().isEmpty) {
      throw const TranscriptionException(
        TranscriptionFailure.invalidRequest,
        'language is required',
      );
    }
    if (startMs < 0 || endMs <= startMs) {
      throw TranscriptionException(
        TranscriptionFailure.invalidRequest,
        'invalid range $startMs..$endMs ms',
      );
    }
    if (state.running) {
      throw const TranscriptionException(
        TranscriptionFailure.busy,
        'the model is already transcribing a chunk',
      );
    }
    state
      ..running = true
      ..cancelRequested = false;
    try {
      final raw = await _backend.transcribe(
        handle.id,
        audioPath: audioPath,
        startMs: startMs,
        endMs: endMs,
        language: language.trim(),
        threads: threads ?? this.threads,
        vadModelPath: vadModelPath,
        onProgress: onProgress == null
            ? null
            : (percent) => onProgress((percent / 100).clamp(0.0, 1.0)),
      );
      // A cancel that raced with the end of the chunk still wins: the caller
      // has already decided to discard the result.
      if (state.cancelRequested) {
        throw const TranscriptionException(TranscriptionFailure.cancelled);
      }
      return mapSegments(raw, startMs: startMs, endMs: endMs);
    } on WhisperException catch (e) {
      throw state.cancelRequested
          ? const TranscriptionException(TranscriptionFailure.cancelled)
          : _map(e);
    } finally {
      state.running = false;
    }
  }

  @override
  void cancel(TranscriptionHandle handle) {
    final state = _states[handle.id];
    if (state == null || !state.running) return;
    state.cancelRequested = true;
    _backend.cancel(handle.id);
  }

  @override
  Future<int> audioDurationMs(String audioPath) async {
    try {
      return await _backend.audioDurationMs(audioPath);
    } on WhisperException catch (e) {
      throw _map(e);
    }
  }

  @override
  Future<void> dispose(TranscriptionHandle handle) async {
    final state = _states.remove(handle.id);
    if (state == null) return;
    if (state.running) state.cancelRequested = true;
    try {
      await _backend.dispose(handle.id);
    } on WhisperException catch (e) {
      throw _map(e);
    }
  }

  _HandleState _stateOf(TranscriptionHandle handle) {
    final state = _states[handle.id];
    if (state == null) {
      throw const TranscriptionException(
        TranscriptionFailure.invalidHandle,
        'the model was disposed',
      );
    }
    return state;
  }
}

class _HandleState {
  var running = false;
  var cancelRequested = false;
}

/// Turns whisper's chunk-relative segments into [TranscriptSegment]s on the
/// file's timeline: shifted by [startMs], clamped to `[startMs, endMs]`, in
/// time order. Segments without text, or that are only a non-speech marker
/// ("[BLANK_AUDIO]", "[MUSIC]"...), are dropped.
List<TranscriptSegment> mapSegments(
  List<RawSegment> raw, {
  required int startMs,
  required int endMs,
}) {
  final result = <TranscriptSegment>[];
  for (final s in raw) {
    final text = s.text.trim();
    if (text.isEmpty || _isNonSpeechMarker(text)) continue;
    final from = (startMs + s.t0Ms).clamp(startMs, endMs);
    final to = (startMs + s.t1Ms).clamp(from, endMs);
    result.add(
      TranscriptSegment(
        start: Duration(milliseconds: from),
        end: Duration(milliseconds: to),
        text: text,
      ),
    );
  }
  result.sort((a, b) => a.start.compareTo(b.start));
  return result;
}

final _bracketed = RegExp(r'^[\[(]([^\])]{1,40})[\])]$');

/// Non-speech tags whisper writes in the language of the audio (en, es, ca),
/// compared in lower case with spaces for underscores.
const _nonSpeechMarkers = {
  'blank audio',
  'silence',
  'silencio',
  'silenci',
  'music',
  'música',
  'musica',
  'música de fons',
  'música de fondo',
  'applause',
  'aplausos',
  'aplaudiments',
  'laughter',
  'laughs',
  'risas',
  'risa',
  'riures',
  'riure',
  'rialles',
  'noise',
  'ruido',
  'soroll',
};

/// Whisper marks silence and music as a bracketed tag: "[BLANK_AUDIO]",
/// "[MUSIC]", "(música)". Only a text that is exactly one of the known tags
/// counts; any other parenthesized text ("(Sí.)", "[Hola]") is real speech.
bool _isNonSpeechMarker(String text) {
  final inner = _bracketed.firstMatch(text)?.group(1);
  if (inner == null) return false;
  return _nonSpeechMarkers.contains(
    inner.replaceAll('_', ' ').trim().toLowerCase(),
  );
}

TranscriptionException _map(WhisperException e) {
  final failure = switch (e.code) {
    WhisperErrorCode.cancelled => TranscriptionFailure.cancelled,
    WhisperErrorCode.argument => TranscriptionFailure.invalidRequest,
    WhisperErrorCode.model => TranscriptionFailure.modelInvalid,
    WhisperErrorCode.decode => TranscriptionFailure.audioUnreadable,
    WhisperErrorCode.unsupportedFormat => TranscriptionFailure.audioUnsupported,
    WhisperErrorCode.engine => TranscriptionFailure.engineFailed,
    WhisperErrorCode.cpuUnsupported ||
    WhisperErrorCode.unavailable => TranscriptionFailure.unsupportedDevice,
    WhisperErrorCode.busy => TranscriptionFailure.busy,
    WhisperErrorCode.invalidHandle => TranscriptionFailure.invalidHandle,
  };
  return TranscriptionException(failure, e.message);
}
