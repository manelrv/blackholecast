import 'dart:async';

import 'package:blackholecast/domain/transcription_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_transcription_engine.dart';

/// The fake stands in for the real engine in job tests: it must keep the
/// contract of [TranscriptionEngine].
void main() {
  test('answers one segment per chunk on the absolute timeline', () async {
    final engine = FakeTranscriptionEngine();
    final handle = await engine.load('/m.bin');
    final progress = <double>[];
    final segments = await engine.transcribeChunk(
      handle,
      audioPath: '/a.mp3',
      startMs: 300000,
      endMs: 600000,
      language: 'ca',
      onProgress: progress.add,
    );
    expect(segments.single.start, const Duration(milliseconds: 300000));
    expect(segments.single.end, const Duration(milliseconds: 600000));
    expect(progress, [0, 0.5, 1]);
    expect(engine.chunks.single.language, 'ca');
  });

  test('cancel ends a waiting chunk; the next chunk runs', () async {
    final engine = FakeTranscriptionEngine()..gate = Completer<void>();
    final handle = await engine.load('/m.bin');
    final running = engine.transcribeChunk(
      handle,
      audioPath: '/a.mp3',
      startMs: 0,
      endMs: 1000,
      language: 'en',
    );
    await pumpEventQueue();
    engine.cancel(handle);
    await expectLater(
      running,
      throwsA(
        isA<TranscriptionException>().having(
          (e) => e.isCancelled,
          'isCancelled',
          true,
        ),
      ),
    );
    engine.gate = null;
    final again = await engine.transcribeChunk(
      handle,
      audioPath: '/a.mp3',
      startMs: 0,
      endMs: 1000,
      language: 'en',
    );
    expect(again, hasLength(1));
  });

  test('refuses a disposed handle and counts live handles', () async {
    final engine = FakeTranscriptionEngine();
    final handle = await engine.load('/m.bin');
    expect(engine.liveHandles, 1);
    await engine.dispose(handle);
    expect(engine.liveHandles, 0);
    await expectLater(
      engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
      ),
      throwsA(
        isA<TranscriptionException>().having(
          (e) => e.failure,
          'failure',
          TranscriptionFailure.invalidHandle,
        ),
      ),
    );
  });

  test('load and chunk errors can be scripted', () async {
    final engine = FakeTranscriptionEngine()
      ..loadError = const TranscriptionException(
        TranscriptionFailure.modelInvalid,
      );
    await expectLater(
      engine.load('/m.bin'),
      throwsA(isA<TranscriptionException>()),
    );
    engine.loadError = null;
    final handle = await engine.load('/m.bin');
    engine.chunkError = const TranscriptionException(
      TranscriptionFailure.engineFailed,
    );
    await expectLater(
      engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1,
        language: 'en',
      ),
      throwsA(isA<TranscriptionException>()),
    );
  });
}
