import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'backend.dart';
import 'bindings.dart';

const int _errorBufferSize = 1024;

final _inFlight = InFlight();

/// [WhisperBackend] over dart:ffi. Every blocking native call runs on its own
/// short-lived isolate; the native engine pointer (an address) travels between
/// isolates as an int, and `bhc_engine_cancel` is called from the caller's
/// isolate, which is safe because it only sets an atomic flag.
///
/// The jobs sent to workers are top-level functions with plain-data arguments:
/// a closure would drag its whole enclosing scope (including the caller's
/// progress callback) into the isolate message.
class NativeWhisperBackend implements WhisperBackend {
  const NativeWhisperBackend();

  @override
  Future<int> load(String modelPath, {bool useGpu = true}) {
    Bindings.open(); // fail fast, on the caller's isolate, when not available
    return runInWorker<_LoadArgs, int>(_loadJob, _LoadArgs(modelPath, useGpu));
  }

  @override
  Future<void> dispose(int handle) async {
    // Cancel first, then wait for the transcription worker (it may not have
    // entered native code yet, so the native mutex alone cannot order them).
    final b = Bindings.open();
    await _inFlight.disposeHandle(
      handle,
      cancel: () => b.engineCancel(Pointer<Void>.fromAddress(handle)),
      free: () => runInWorker<int, void>(_freeJob, handle),
    );
  }

  @override
  void cancel(int handle) {
    Bindings.open().engineCancel(Pointer<Void>.fromAddress(handle));
  }

  @override
  Future<int> audioDurationMs(String audioPath) {
    Bindings.open();
    return runInWorker<String, int>(_durationJob, audioPath);
  }

  @override
  Future<List<RawSegment>> transcribe(
    int handle, {
    required String audioPath,
    required int startMs,
    required int endMs,
    required String language,
    int threads = 0,
    String? vadModelPath,
    void Function(int percent)? onProgress,
  }) {
    Bindings.open();
    final run = runInWorker<_TranscribeArgs, List<RawSegment>>(
      _transcribeJob,
      _TranscribeArgs(
        handle,
        audioPath,
        startMs,
        endMs,
        language,
        threads,
        vadModelPath,
      ),
      onMessage: (m) => onProgress?.call(m as int),
    );
    return _inFlight.track(handle, run);
  }
}

class _LoadArgs {
  const _LoadArgs(this.modelPath, this.useGpu);
  final String modelPath;
  final bool useGpu;
}

class _TranscribeArgs {
  const _TranscribeArgs(
    this.handle,
    this.audioPath,
    this.startMs,
    this.endMs,
    this.language,
    this.threads,
    this.vadModelPath,
  );
  final int handle;
  final String audioPath;
  final int startMs;
  final int endMs;
  final String language;
  final int threads;
  final String? vadModelPath;
}

typedef WorkerPost = void Function(Object?);

Never _throwNative(int rc, Pointer<Uint8> err) => throw WhisperException(
  errorCodeFromNative(rc),
  readUtf8Buffer(err, _errorBufferSize),
);

int _loadJob(_LoadArgs a, WorkerPost post) {
  final b = Bindings.open();
  final path = a.modelPath.toNativeUtf8();
  final out = calloc<Pointer<Void>>();
  final err = calloc<Uint8>(_errorBufferSize);
  try {
    final rc = b.engineLoad(path, a.useGpu ? 1 : 0, out, err, _errorBufferSize);
    if (rc != 0) _throwNative(rc, err);
    return out.value.address;
  } finally {
    calloc.free(path);
    calloc.free(out);
    calloc.free(err);
  }
}

void _freeJob(int handle, WorkerPost post) {
  Bindings.open().engineFree(Pointer<Void>.fromAddress(handle));
}

int _durationJob(String audioPath, WorkerPost post) {
  final b = Bindings.open();
  final path = audioPath.toNativeUtf8();
  final out = calloc<Int64>();
  final err = calloc<Uint8>(_errorBufferSize);
  try {
    final rc = b.audioDuration(path, out, err, _errorBufferSize);
    if (rc != 0) _throwNative(rc, err);
    return out.value;
  } finally {
    calloc.free(path);
    calloc.free(out);
    calloc.free(err);
  }
}

List<RawSegment> _transcribeJob(_TranscribeArgs a, WorkerPost post) {
  final b = Bindings.open();
  final path = a.audioPath.toNativeUtf8();
  final lang = a.language.toNativeUtf8();
  final vad = a.vadModelPath?.toNativeUtf8();
  final out = calloc<Pointer<Void>>();
  final err = calloc<Uint8>(_errorBufferSize);
  // whisper.cpp reports progress on the thread that called bhc_transcribe,
  // this isolate's thread, inside the FFI call: a synchronous isolate-local
  // callback is allowed there.
  final progress = NativeCallable<ProgressNative>.isolateLocal((
    int percent,
    Pointer<Void> user,
  ) {
    post(percent);
  });
  try {
    final rc = b.transcribe(
      Pointer<Void>.fromAddress(a.handle),
      path,
      a.startMs,
      a.endMs,
      lang,
      a.threads,
      vad ?? nullptr,
      progress.nativeFunction,
      nullptr,
      out,
      err,
      _errorBufferSize,
    );
    if (rc != 0) _throwNative(rc, err);
    final result = out.value;
    try {
      final n = b.resultCount(result);
      return [
        for (var i = 0; i < n; i++)
          RawSegment(
            t0Ms: b.resultT0(result, i),
            t1Ms: b.resultT1(result, i),
            text: _readCString(b.resultText(result, i)),
            noSpeechProbability: b.resultNoSpeech(result, i),
          ),
      ];
    } finally {
      b.resultFree(result);
    }
  } finally {
    progress.close();
    calloc.free(path);
    calloc.free(lang);
    if (vad != null) calloc.free(vad);
    calloc.free(out);
    calloc.free(err);
  }
}

String _readCString(Pointer<Utf8> p) {
  if (p == nullptr) return '';
  return readUtf8Buffer(p.cast<Uint8>(), p.length + 1);
}

/// Runs `job(arg, post)` on a new isolate; values it posts reach [onMessage];
/// its return value (or [WhisperException]) completes the future.
Future<R> runInWorker<A, R>(
  R Function(A arg, WorkerPost post) job,
  A arg, {
  void Function(Object?)? onMessage,
}) async {
  final messages = ReceivePort();
  final exit = ReceivePort();
  final errors = ReceivePort();
  final completer = Completer<R>();
  void fail(Object e) {
    if (!completer.isCompleted) completer.completeError(e);
  }

  messages.listen((m) {
    if (m is List && m.length == 2 && m[0] == 'done') {
      if (!completer.isCompleted) completer.complete(m[1] as R);
    } else if (m is List && m.length == 3 && m[0] == 'error') {
      fail(
        WhisperException(WhisperErrorCode.values[m[1] as int], m[2] as String),
      );
    } else {
      onMessage?.call(m);
    }
  });
  exit.listen((_) {
    fail(
      const WhisperException(
        WhisperErrorCode.engine,
        'the transcription worker stopped unexpectedly',
      ),
    );
  });
  errors.listen((e) {
    fail(WhisperException(WhisperErrorCode.engine, 'worker error: $e'));
  });
  try {
    await Isolate.spawn<List<Object?>>(
      _entry<A, R>,
      [job, arg, messages.sendPort],
      onExit: exit.sendPort,
      onError: errors.sendPort,
      errorsAreFatal: true,
    );
    return await completer.future;
  } finally {
    messages.close();
    exit.close();
    errors.close();
  }
}

void _entry<A, R>(List<Object?> message) {
  final job = message[0] as R Function(A, WorkerPost);
  final arg = message[1] as A;
  final port = message[2] as SendPort;
  try {
    final value = job(arg, port.send);
    port.send(['done', value]);
  } on WhisperException catch (e) {
    port.send(['error', e.code.index, e.message]);
  }
}

/// Pending native calls per engine address: an engine is never freed while a
/// worker for it is still starting or running.
class InFlight {
  final _pending = <int, Set<Future<void>>>{};

  /// Number of handles with a retained entry. For tests only.
  int get trackedHandleCount => _pending.length;

  /// Registers [call] (already started) against [handle].
  Future<T> track<T>(int handle, Future<T> call) {
    final done = call.then<void>((_) {}, onError: (Object _) {});
    final set = _pending.putIfAbsent(handle, () => {})..add(done);
    done.whenComplete(() {
      set.remove(done);
      if (set.isEmpty && identical(_pending[handle], set)) {
        _pending.remove(handle);
      }
    });
    return call;
  }

  /// Cancels, waits for the tracked calls of [handle] (errors ignored), frees.
  Future<void> disposeHandle(
    int handle, {
    required void Function() cancel,
    required Future<void> Function() free,
  }) async {
    cancel();
    await Future.wait((_pending[handle] ?? {}).toList());
    try {
      await free();
    } finally {
      _pending.remove(handle);
    }
  }
}
