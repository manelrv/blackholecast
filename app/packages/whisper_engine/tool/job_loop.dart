// Reproduces the app's job loop on the host: load once, then sequential
// 5-minute chunks over a long file, like EngineTranscriptionJobs does; also
// stresses the worker completion protocol with many short calls.
//
//   SMOKE_SCRIPT=tool/job_loop.dart tool/native_smoke.sh <model.bin> <audio>
//
// Env: SMOKE_LANGUAGE (default "es"), LOOP_GPU=0|1 (default 1),
// LOOP_MAX_CHUNKS (default all), LOOP_ROUNDS (default 1),
// LOOP_BLOCK_MS (busy-block the caller isolate after starting a chunk),
// LOOP_DELAY_MS (pause between chunks), LOOP_SHORT_CALLS (default 200; short worker calls: duration, tiny chunk).
// Exits 1 on the first error, printing its exact text.
import 'dart:io';

import 'package:whisper_engine/whisper_engine.dart';

const _chunkMs = 5 * 60 * 1000;

Future<void> main(List<String> args) async {
  // The loop never runs VAD; refuse a VAD model rather than report a
  // configuration it did not exercise.
  if (args.length != 2) {
    stderr.writeln('job_loop.dart takes <model.bin> <audio> only (no VAD).');
    exit(2);
  }
  final model = args[0];
  final audio = args[1];
  final env = Platform.environment;
  final lang = env['SMOKE_LANGUAGE'] ?? 'es';
  final gpu = env['LOOP_GPU'] != '0';
  final rounds = int.tryParse(env['LOOP_ROUNDS'] ?? '') ?? 1;
  final maxChunks = int.tryParse(env['LOOP_MAX_CHUNKS'] ?? '') ?? 1 << 30;
  final shortCalls = int.tryParse(env['LOOP_SHORT_CALLS'] ?? '') ?? 200;
  final blockMs = int.tryParse(env['LOOP_BLOCK_MS'] ?? '') ?? 0;
  final delayMs = int.tryParse(env['LOOP_DELAY_MS'] ?? '') ?? 0;
  const backend = NativeWhisperBackend();
  final sw = Stopwatch()..start();
  void log(String m) => stdout.writeln('[${sw.elapsed}] $m');

  var failed = false;
  for (var r = 0; r < rounds && !failed; r++) {
    final total = await backend.audioDurationMs(audio);
    final handle = await backend.load(model, useGpu: gpu);
    log('round $r gpu=$gpu duration=${total}ms handle=$handle');
    try {
      var chunk = 0;
      for (var s = 0; s < total && chunk < maxChunks; s += _chunkMs, chunk++) {
        final e = (s + _chunkMs + 60000 > total) ? total : s + _chunkMs;
        final t0 = sw.elapsed;
        try {
          final pending = backend.transcribe(
            handle,
            audioPath: audio,
            startMs: s,
            endMs: e,
            language: lang,
          );
          // Block this isolate so the worker's messages pile up unread.
          final block = Stopwatch()..start();
          while (block.elapsedMilliseconds < blockMs) {}
          final segs = await pending;
          log(
            'chunk ${chunk + 1} $s..$e ok ${segs.length} segments '
            'in ${(sw.elapsed - t0).inSeconds}s',
          );
        } catch (err) {
          log('chunk ${chunk + 1} $s..$e FAILED: $err');
          failed = true;
          break;
        }
        if (delayMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: delayMs));
        }
        if (e == total) break;
      }
      // Stress the completion protocol: many short sequential worker calls.
      for (var i = 0; i < shortCalls && !failed; i++) {
        try {
          if (i.isEven) {
            await backend.audioDurationMs(audio);
          } else {
            await backend.transcribe(
              handle,
              audioPath: audio,
              startMs: 0,
              endMs: 1,
              language: lang,
            );
          }
        } catch (err) {
          log('short call $i FAILED: $err');
          failed = true;
        }
      }
      if (!failed) log('$shortCalls short calls ok');
    } finally {
      await backend.dispose(handle);
    }
  }
  stdout.writeln(failed ? 'RESULT FAIL' : 'RESULT OK');
  exit(failed ? 1 : 0);
}
