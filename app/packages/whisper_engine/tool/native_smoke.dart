// Native smoke test of the whisper_engine library on the host (macOS). Not run
// in CI: it needs a ggml model and an audio file.
//
//   tool/native_smoke.sh <model.bin> <audio.(mp3|m4a|wav|...)> [silero-vad.bin]
//
// which builds the library, then runs this script with WHISPER_ENGINE_LIB set.
// Checks: duration, chunk decoding (length and alignment against a full
// decode), transcription of the whole file and of two chunks (absolute times),
// progress, cancel, error reporting and (when given) VAD.
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:whisper_engine/whisper_engine.dart';

var _failures = 0;

void check(bool ok, String what) {
  stdout.writeln('${ok ? 'PASS' : 'FAIL'}  $what');
  if (!ok) _failures++;
}

typedef DecodeNative = Int32 Function(
  Pointer<Utf8>,
  Int64,
  Int64,
  Pointer<Int32>,
  Pointer<Pointer<Float>>,
  Pointer<Int64>,
  Pointer<Uint8>,
  Int32,
);
typedef DecodeFn = int Function(
  Pointer<Utf8>,
  int,
  int,
  Pointer<Int32>,
  Pointer<Pointer<Float>>,
  Pointer<Int64>,
  Pointer<Uint8>,
  int,
);

List<double> decode(DecodeFn fn, String path, int startMs, int endMs) {
  final p = path.toNativeUtf8();
  final out = calloc<Pointer<Float>>();
  final count = calloc<Int64>();
  final err = calloc<Uint8>(512);
  try {
    final rc = fn(p, startMs, endMs, nullptr, out, count, err, 512);
    if (rc != 0) {
      throw StateError('decode rc=$rc ${err.cast<Utf8>().toDartString()}');
    }
    return out.value.asTypedList(count.value).toList();
  } finally {
    calloc.free(p);
    calloc.free(out);
    calloc.free(count);
    calloc.free(err);
  }
}

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: native_smoke.dart <model> <audio> [vad-model]');
    exit(64);
  }
  final model = args[0];
  final audio = args[1];
  final vad = args.length > 2 ? args[2] : null;
  final lang = Platform.environment['SMOKE_LANGUAGE'] ?? 'en';
  final lib = DynamicLibrary.open(Platform.environment['WHISPER_ENGINE_LIB']!);
  final decodeFn = lib.lookupFunction<DecodeNative, DecodeFn>(
    'bhc_decode_pcm16k',
  );
  final verFn = lib
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'bhc_whisper_version',
      );
  final infoFn = lib
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'bhc_system_info',
      );
  stdout.writeln('whisper.cpp ${verFn().toDartString()}');
  stdout.writeln('system: ${infoFn().toDartString()}');

  const backend = NativeWhisperBackend();
  final total = await backend.audioDurationMs(audio);
  stdout.writeln('duration: $total ms');
  check(total > 0, 'audioDurationMs > 0');

  // Decoding: length of the full decode, and a middle range vs. the same range
  // of the full decode.
  final full = decode(decodeFn, audio, 0, -1);
  check(
    (full.length - total * 16).abs() <= total * 16 * 0.02 + 800,
    'full decode length ${full.length} ~ ${total * 16}',
  );
  final peak = full.fold<double>(0, (m, v) => math.max(m, v.abs()));
  check(peak > 0.05 && peak <= 1.5, 'decoded audio is not silent (peak $peak)');
  final s0 = total ~/ 4, s1 = total ~/ 2;
  final part = decode(decodeFn, audio, s0, s1);
  check(
    (part.length - (s1 - s0) * 16).abs() <= 160,
    'range decode length ${part.length} ~ ${(s1 - s0) * 16}',
  );
  // Best alignment of the range inside the full decode.
  var bestLag = 0;
  var bestCorr = -2.0;
  for (var lag = -800; lag <= 800; lag += 1) {
    final off = s0 * 16 + lag;
    if (off < 0 || off + part.length > full.length) continue;
    var dot = 0.0, a = 0.0, b = 0.0;
    for (var i = 0; i < part.length; i += 4) {
      final x = part[i], y = full[off + i];
      dot += x * y;
      a += x * x;
      b += y * y;
    }
    final c = dot / math.sqrt(a * b + 1e-12);
    if (c > bestCorr) {
      bestCorr = c;
      bestLag = lag;
    }
  }
  stdout.writeln(
    'range alignment: best lag $bestLag samples (${bestLag / 16} ms), corr ${bestCorr.toStringAsFixed(4)}',
  );
  check(
    bestCorr > 0.98 && bestLag.abs() <= 160,
    'range decode aligned with full decode (<= 10 ms)',
  );

  // Model and whole-file transcription.
  final sw = Stopwatch()..start();
  final handle = await backend.load(model);
  stdout.writeln('load: ${sw.elapsedMilliseconds} ms');
  sw.reset();
  final progress = <int>[];
  final segs = await backend.transcribe(
    handle,
    audioPath: audio,
    startMs: 0,
    endMs: total,
    language: lang,
    vadModelPath: vad,
    onProgress: progress.add,
  );
  stdout.writeln(
    'transcribe: ${sw.elapsedMilliseconds} ms, ${segs.length} segments, progress $progress',
  );
  for (final s in segs) {
    stdout.writeln('  [${s.t0Ms} - ${s.t1Ms}] ${s.text}');
  }
  check(segs.isNotEmpty, 'whole file: at least one segment');
  check(progress.isNotEmpty && progress.last == 100, 'progress reaches 100');
  check(
    progress.every((p) => p >= 0 && p <= 100) &&
        List.generate(
          progress.length - 1,
          (i) => progress[i] <= progress[i + 1],
        ).every((x) => x),
    'progress is monotonic within 0-100',
  );

  // Two chunks: times are relative to each chunk start.
  final mid = total ~/ 2;
  final a = await backend.transcribe(
    handle,
    audioPath: audio,
    startMs: 0,
    endMs: mid,
    language: lang,
    vadModelPath: vad,
  );
  final b = await backend.transcribe(
    handle,
    audioPath: audio,
    startMs: mid,
    endMs: total,
    language: lang,
    vadModelPath: vad,
  );
  stdout.writeln('chunk A: ${a.map((s) => s.text.trim()).join(' | ')}');
  stdout.writeln(
    'chunk B (starts at $mid ms): ${b.map((s) => '[${s.t0Ms}] ${s.text.trim()}').join(' | ')}',
  );
  check(
    a.every((s) => s.t0Ms >= 0 && s.t1Ms <= mid + 1500),
    'chunk A segment times relative to chunk start',
  );
  check(
    b.every((s) => s.t0Ms >= 0 && s.t1Ms <= total - mid + 1500),
    'chunk B segment times relative to chunk start',
  );

  // Cancel: abort a transcription that has just started.
  final running = backend.transcribe(
    handle,
    audioPath: audio,
    startMs: 0,
    endMs: total,
    language: lang,
  );
  await Future<void>.delayed(const Duration(milliseconds: 30));
  backend.cancel(handle);
  try {
    await running;
    stdout.writeln(
      'NOTE  transcription finished before the cancel landed (short audio)',
    );
  } on WhisperException catch (e) {
    check(e.code == WhisperErrorCode.cancelled, 'cancel -> ${e.code.name}');
  }
  final after = await backend.transcribe(
    handle,
    audioPath: audio,
    startMs: 0,
    endMs: mid,
    language: lang,
  );
  check(after.isNotEmpty, 'engine usable after a cancel');

  // A cancel issued after a chunk finished must not reach the next chunk.
  backend.cancel(handle);
  final notCancelled = await backend
      .transcribe(
        handle,
        audioPath: audio,
        startMs: 0,
        endMs: mid,
        language: lang,
      )
      .then<Object>((s) => s, onError: (Object e) => e);
  check(
    notCancelled is List<RawSegment> && notCancelled.isNotEmpty,
    'a cancel after a finished chunk does not cancel the next one',
  );

  // A cancel issued right after the call, before the worker started it, lands.
  final early = backend.transcribe(
    handle,
    audioPath: audio,
    startMs: 0,
    endMs: total,
    language: lang,
  );
  backend.cancel(handle);
  try {
    await early;
    check(false, 'cancel before the worker started: expected cancelled');
  } on WhisperException catch (e) {
    check(
      e.code == WhisperErrorCode.cancelled,
      'cancel before the worker started -> ${e.code.name}',
    );
  }
  final afterEarly = await backend.transcribe(
    handle,
    audioPath: audio,
    startMs: 0,
    endMs: mid,
    language: lang,
  );
  check(afterEarly.isNotEmpty, 'engine usable after an early cancel');

  // Errors.
  Future<void> expectError(
    String what,
    WhisperErrorCode code,
    Future<Object?> Function() run,
  ) async {
    try {
      await run();
      check(false, '$what: expected ${code.name}');
    } on WhisperException catch (e) {
      check(e.code == code, '$what -> ${e.code.name}: ${e.message}');
    }
  }

  await expectError(
    'missing audio file',
    WhisperErrorCode.decode,
    () => backend.transcribe(
      handle,
      audioPath: '/nonexistent.mp3',
      startMs: 0,
      endMs: 1000,
      language: lang,
    ),
  );
  await expectError(
    'invalid language',
    WhisperErrorCode.argument,
    () => backend.transcribe(
      handle,
      audioPath: audio,
      startMs: 0,
      endMs: 1000,
      language: 'xx-nope',
    ),
  );
  await expectError(
    'missing VAD model',
    WhisperErrorCode.argument,
    () => backend.transcribe(
      handle,
      audioPath: audio,
      startMs: 0,
      endMs: 1000,
      language: lang,
      vadModelPath: '/nonexistent-vad.bin',
    ),
  );
  await expectError(
    'missing model file',
    WhisperErrorCode.model,
    () => backend.load('/nonexistent-model.bin'),
  );
  // Scratch files live in a directory private to this run, removed at the end.
  final scratch = Directory.systemTemp.createTempSync('whisper_smoke_');
  try {
    final junk = File('${scratch.path}/junk.bin')
      ..writeAsBytesSync(List.filled(4096, 7));
    await expectError(
      'invalid model file',
      WhisperErrorCode.model,
      () => backend.load(junk.path),
    );
    final notAudio = File('${scratch.path}/text.mp3')
      ..writeAsStringSync('not audio');
    await expectError(
      'not an audio file',
      WhisperErrorCode.unsupportedFormat,
      () => backend.transcribe(
        handle,
        audioPath: notAudio.path,
        startMs: 0,
        endMs: 1000,
        language: lang,
      ),
    );
  } finally {
    scratch.deleteSync(recursive: true);
  }

  // A handle that was disposed is invalid, and a new engine never inherits it
  // (the allocator may reuse the native address).
  final stale = await backend.load(model, useGpu: false);
  await backend.dispose(stale);
  final fresh = await backend.load(model, useGpu: false);
  check(fresh != stale, 'a new engine gets a new handle id');
  await expectError(
    'transcribe on a disposed handle',
    WhisperErrorCode.invalidHandle,
    () => backend.transcribe(
      stale,
      audioPath: audio,
      startMs: 0,
      endMs: 1000,
      language: lang,
    ),
  );
  backend.cancel(stale); // must not touch the fresh engine
  final onFresh = await backend.transcribe(
    fresh,
    audioPath: audio,
    startMs: 0,
    endMs: 5000,
    language: lang,
  );
  check(onFresh.isNotEmpty, 'the new engine is unaffected by the stale handle');
  await backend.dispose(fresh);

  // Dispose racing a just-started transcription, with the real backend: the
  // free must wait for the worker (no use-after-free), the transcription ends
  // (completed or cancelled) and the free completes. Alternates dispose right
  // after the call with dispose after a short delay.
  const rounds = 20;
  var raceOk = true;
  var completed = 0, cancelled = 0;
  for (var i = 0; i < rounds; i++) {
    final h = await backend.load(model, useGpu: false);
    final run = backend.transcribe(
      h,
      audioPath: audio,
      startMs: 0,
      endMs: total,
      language: lang,
    );
    Object? outcome;
    final runDone = run.then<void>(
      (_) => outcome = 'completed',
      onError: (Object e) => outcome = e,
    );
    if (i.isOdd) await Future<void>.delayed(Duration(milliseconds: 5 + i * 3));
    try {
      await backend.dispose(h).timeout(const Duration(seconds: 120));
    } catch (e) {
      raceOk = false;
      stdout.writeln('  round $i: dispose failed: $e');
    }
    await runDone.timeout(const Duration(seconds: 120));
    if (outcome == 'completed') {
      completed++;
    } else if (outcome is WhisperException &&
        (outcome as WhisperException).code == WhisperErrorCode.cancelled) {
      cancelled++;
    } else {
      raceOk = false;
      stdout.writeln('  round $i: unexpected outcome: $outcome');
    }
  }
  stdout.writeln(
    'dispose race: $completed completed, $cancelled cancelled of $rounds',
  );
  check(
    raceOk && completed + cancelled == rounds,
    'dispose racing a starting transcription: no crash, run ends, free completes ($rounds rounds)',
  );

  await backend.dispose(handle);
  stdout.writeln(
    _failures == 0 ? 'ALL CHECKS PASSED' : '$_failures CHECK(S) FAILED',
  );
  exit(_failures == 0 ? 0 : 1);
}
