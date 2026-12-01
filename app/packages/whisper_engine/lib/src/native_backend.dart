import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'backend.dart';
import 'bindings.dart';

const int _errorBufferSize = 1024;

final _inFlight = InFlight();
final _handles = HandleTable();

/// [WhisperBackend] over dart:ffi. Every blocking native call runs on its own
/// short-lived isolate; the native engine pointer (an address) travels between
/// isolates as an int, and `bhc_engine_cancel` is called from the caller's
/// isolate, which is safe because it only sets atomic flags. Callers only see
/// ids issued by a [HandleTable], never the address, and every transcription
/// carries an operation id so a cancel can only reach the call it was meant for.
///
/// The jobs sent to workers are top-level functions with plain-data arguments:
/// a closure would drag its whole enclosing scope (including the caller's
/// progress callback) into the isolate message.
class NativeWhisperBackend implements WhisperBackend {
  const NativeWhisperBackend();

  @override
  Future<int> load(String modelPath, {bool useGpu = true}) {
    Bindings.open(); // fail fast, on the caller's isolate, when not available
    return runInWorker<_LoadArgs, int>(
      _loadJob,
      _LoadArgs(modelPath, useGpu),
    ).then(_handles.register);
  }

  @override
  Future<void> dispose(int handle) async {
    // Cancel first, then wait for the transcription worker (it may not have
    // entered native code yet, so the native mutex alone cannot order them).
    final b = Bindings.open();
    final address = _handles.addressOf(handle);
    final ops = _handles.activeOperations(handle);
    _handles.remove(handle); // a second dispose, or a late call, is invalid
    await _inFlight.disposeHandle(
      handle,
      cancel: () {
        for (final op in ops) {
          b.engineCancel(Pointer<Void>.fromAddress(address), op);
        }
      },
      free: () => runInWorker<int, void>(_freeJob, address),
    );
  }

  /// Cancels the transcriptions running on [handle] now. A stale handle is
  /// ignored: it can never reach another engine.
  @override
  void cancel(int handle) {
    final address = _handles.addressOrNull(handle);
    if (address == null) return;
    final b = Bindings.open();
    for (final op in _handles.activeOperations(handle)) {
      b.engineCancel(Pointer<Void>.fromAddress(address), op);
    }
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
    final address = _handles.addressOf(handle);
    final op = _handles.beginOperation(handle);
    final run = runInWorker<_TranscribeArgs, List<RawSegment>>(
      _transcribeJob,
      _TranscribeArgs(
        address,
        op,
        audioPath,
        startMs,
        endMs,
        language,
        threads,
        vadModelPath,
      ),
      onMessage: (m) => onProgress?.call(m as int),
    );
    run.then<void>(
      (_) => _handles.endOperation(handle, op),
      onError: (Object _) => _handles.endOperation(handle, op),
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
    this.address,
    this.operation,
    this.audioPath,
    this.startMs,
    this.endMs,
    this.language,
    this.threads,
    this.vadModelPath,
  );
  final int address;
  final int operation;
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
      Pointer<Void>.fromAddress(a.address),
      a.operation,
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

/// Collects what a worker isolate sends, in the order it sent it. Everything
/// travels on one port (progress values, the result or error, and finally the
/// `null` the VM posts when the isolate exits), so the exit can never overtake
/// the result: an exit after the outcome is ignored, an exit without one means
/// the worker died.
class WorkerReplies<R> {
  WorkerReplies({this.onMessage});

  final void Function(Object?)? onMessage;
  final _completer = Completer<R>();

  Future<R> get future => _completer.future;

  void receive(Object? m) {
    if (m == null) {
      _fail(
        const WhisperException(
          WhisperErrorCode.engine,
          'the transcription worker stopped unexpectedly',
        ),
      );
    } else if (m is List && m.length == 2 && m[0] == 'done') {
      if (!_completer.isCompleted) _completer.complete(m[1] as R);
    } else if (m is List && m.length == 3 && m[0] == 'error') {
      _fail(
        WhisperException(WhisperErrorCode.values[m[1] as int], m[2] as String),
      );
    } else if (m is List && m.length == 2 && m[0] == 'failure') {
      _fail(WhisperException(WhisperErrorCode.engine, 'worker error: ${m[1]}'));
    } else {
      onMessage?.call(m);
    }
  }

  void _fail(Object e) {
    if (!_completer.isCompleted) _completer.completeError(e);
  }
}

/// Runs `job(arg, post)` on a new isolate; values it posts reach [onMessage];
/// its return value (or [WhisperException]) completes the future.
Future<R> runInWorker<A, R>(
  R Function(A arg, WorkerPost post) job,
  A arg, {
  void Function(Object?)? onMessage,
}) async {
  final port = ReceivePort();
  final replies = WorkerReplies<R>(onMessage: onMessage);
  port.listen(replies.receive);
  try {
    await Isolate.spawn<List<Object?>>(
      _entry<A, R>,
      [job, arg, port.sendPort],
      onExit: port.sendPort,
      errorsAreFatal: true,
    );
    return await replies.future;
  } finally {
    port.close();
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
  } catch (e) {
    port.send(['failure', '$e']);
  }
}

/// What the backend hands out for native engines: ids that are never reused
/// (an engine address can be, once freed) mapped to the address, and the
/// operation ids of the transcriptions running on each.
class HandleTable {
  var _nextId = 1;
  var _nextOperation = 1;
  final _addresses = <int, int>{};
  final _operations = <int, Set<int>>{};

  /// A fresh id for the engine at [address].
  int register(int address) {
    final id = _nextId++;
    _addresses[id] = address;
    return id;
  }

  int? addressOrNull(int id) => _addresses[id];

  /// The engine address of [id]; [WhisperErrorCode.invalidHandle] when the
  /// handle was freed (or never issued).
  int addressOf(int id) =>
      _addresses[id] ??
      (throw const WhisperException(
        WhisperErrorCode.invalidHandle,
        'the model was disposed',
      ));

  void remove(int id) {
    _addresses.remove(id);
    _operations.remove(id);
  }

  /// Starts a transcription on [id]; returns its operation id (unique, never 0).
  int beginOperation(int id) {
    addressOf(id);
    final op = _nextOperation++;
    _operations.putIfAbsent(id, () => {}).add(op);
    return op;
  }

  void endOperation(int id, int op) {
    final ops = _operations[id];
    if (ops == null) return;
    ops.remove(op);
    if (ops.isEmpty) _operations.remove(id);
  }

  /// Operations running on [id] (a copy).
  Set<int> activeOperations(int id) => {...?_operations[id]};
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
