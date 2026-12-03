import 'dart:async';

import 'package:blackholecast/data/transcription/whisper_transcription_engine.dart';
import 'package:blackholecast/domain/transcription_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper_engine/src/native_backend.dart'
    show HandleTable, InFlight, WorkerReplies;
import 'package:whisper_engine/whisper_engine.dart';

/// Scriptable [WhisperBackend]: records every call; a transcription waits on
/// [gate] when set, and ends with [WhisperErrorCode.cancelled] when the engine
/// calls [cancel] meanwhile.
class _FakeBackend implements WhisperBackend {
  final loaded = <String>[];
  final transcribed = <Map<String, Object?>>[];
  final cancels = <int>[];
  final disposed = <int>[];
  var nextHandle = 100;

  WhisperException? loadError;
  WhisperException? transcribeError;
  List<RawSegment> result = const [];
  List<int> progress = const [];
  Completer<void>? gate;
  Completer<void>? _cancelled;

  /// False: the native side ignores a cancel that arrives too late (the chunk
  /// had already finished) and answers normally.
  bool cancelEndsTranscription = true;
  int duration = 90000;
  WhisperException? durationError;

  @override
  Future<int> load(String modelPath, {bool useGpu = true}) async {
    loaded.add('$modelPath gpu=$useGpu');
    final error = loadError;
    if (error != null) throw error;
    return nextHandle++;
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
  }) async {
    transcribed.add({
      'handle': handle,
      'audio': audioPath,
      'start': startMs,
      'end': endMs,
      'language': language,
      'threads': threads,
      'vad': vadModelPath,
    });
    for (final p in progress) {
      onProgress?.call(p);
    }
    final wait = gate;
    if (wait != null) {
      final cancelled = _cancelled = Completer<void>();
      await Future.any([wait.future, cancelled.future]);
      if (cancelled.isCompleted) {
        throw const WhisperException(WhisperErrorCode.cancelled, 'cancelled');
      }
    }
    final error = transcribeError;
    if (error != null) throw error;
    return result;
  }

  @override
  void cancel(int handle) {
    cancels.add(handle);
    if (cancelEndsTranscription) _cancelled?.complete();
  }

  @override
  Future<void> dispose(int handle) async {
    // Like the native free, a running transcription is aborted first.
    _cancelled?.complete();
    disposed.add(handle);
  }

  @override
  Future<int> audioDurationMs(String audioPath) async {
    final error = durationError;
    if (error != null) throw error;
    return duration;
  }
}

RawSegment raw(int t0, int t1, String text) =>
    RawSegment(t0Ms: t0, t1Ms: t1, text: text);

Future<void> expectFailure(
  Future<Object?> future,
  TranscriptionFailure failure,
) async {
  await expectLater(
    future,
    throwsA(
      isA<TranscriptionException>().having(
        (e) => e.failure,
        'failure',
        failure,
      ),
    ),
  );
}

void main() {
  late _FakeBackend backend;
  late WhisperTranscriptionEngine engine;

  setUp(() {
    backend = _FakeBackend();
    engine = WhisperTranscriptionEngine(backend: backend);
  });

  group('segment times', () {
    test('become absolute: the chunk start is added to whisper\'s times', () {
      final segments = mapSegments(
        [raw(0, 4200, ' Hola'), raw(4200, 9000, ' què tal')],
        startMs: 300000,
        endMs: 600000,
      );
      expect(segments.map((s) => s.start.inMilliseconds), [300000, 304200]);
      expect(segments.map((s) => s.end!.inMilliseconds), [304200, 309000]);
      expect(segments.map((s) => s.text), ['Hola', 'què tal']);
    });

    test('a segment that runs past the chunk end is clamped to it', () {
      final segments = mapSegments(
        [raw(298000, 305000, 'cut by the chunk edge')],
        startMs: 0,
        endMs: 300000,
      );
      expect(segments.single.start, const Duration(milliseconds: 298000));
      expect(segments.single.end, const Duration(milliseconds: 300000));
    });

    test('a segment that starts past the chunk end collapses onto it', () {
      // The padded silence of a very short chunk can produce times beyond it.
      final segments = mapSegments(
        [raw(2500, 3000, 'ghost')],
        startMs: 1000,
        endMs: 2000,
      );
      expect(segments.single.start, const Duration(milliseconds: 2000));
      expect(segments.single.end, const Duration(milliseconds: 2000));
    });

    test('are in time order whatever order whisper returned', () {
      final segments = mapSegments(
        [raw(5000, 6000, 'second'), raw(0, 5000, 'first')],
        startMs: 10000,
        endMs: 20000,
      );
      expect(segments.map((s) => s.text), ['first', 'second']);
    });

    test('drop empty text and non-speech markers, keep real sentences', () {
      final segments = mapSegments(
        [
          raw(0, 1000, '   '),
          raw(1000, 2000, ' [BLANK_AUDIO]'),
          raw(2000, 3000, '[MUSIC]'),
          raw(3000, 4000, ' (música)'),
          raw(4000, 5000, '(laughs) that was fun'),
          raw(5000, 6000, ' He said (quietly) yes.'),
        ],
        startMs: 0,
        endMs: 10000,
      );
      expect(segments.map((s) => s.text), [
        '(laughs) that was fun',
        'He said (quietly) yes.',
      ]);
    });

    test('no segments in, none out', () {
      expect(mapSegments(const [], startMs: 0, endMs: 1000), isEmpty);
    });

    test('drop only the known non-speech markers, in en, es and ca', () {
      final markers = [
        '[BLANK_AUDIO]',
        '[Blank Audio]',
        '[MUSIC]',
        '(music)',
        '[Música]',
        '(música)',
        '[Música de fons]',
        '(risas)',
        '[Risas]',
        '(riures)',
        '[Aplausos]',
        '(aplaudiments)',
        '(applause)',
        '[silencio]',
        '[Silenci]',
        '(laughter)',
      ];
      final segments = mapSegments(
        [for (var i = 0; i < markers.length; i++) raw(i, i + 1, markers[i])],
        startMs: 0,
        endMs: 100000,
      );
      expect(segments, isEmpty);
    });

    test('keep short fully parenthesized or bracketed speech', () {
      final speech = [
        '(Sí.)',
        '(No.)',
        '[Hola]',
        '(¿Qué?)',
        '(Okay)',
        '[Gracias]',
      ];
      final segments = mapSegments(
        [for (var i = 0; i < speech.length; i++) raw(i, i + 1, speech[i])],
        startMs: 0,
        endMs: 100000,
      );
      expect(segments.map((s) => s.text), speech);
    });
  });

  group('transcribeChunk', () {
    test('passes the request through and answers absolute segments', () async {
      backend.result = [raw(0, 3000, ' One.'), raw(3000, 7000, ' Two.')];
      final handle = await engine.load('/models/small.bin');
      final segments = await engine.transcribeChunk(
        handle,
        audioPath: '/episodes/a.mp3',
        startMs: 600000,
        endMs: 900000,
        language: 'ca',
      );

      expect(backend.loaded, ['/models/small.bin gpu=true']);
      expect(backend.transcribed.single, {
        'handle': handle.id,
        'audio': '/episodes/a.mp3',
        'start': 600000,
        'end': 900000,
        'language': 'ca',
        'threads': 0,
        'vad': null,
      });
      expect(segments.map((s) => (s.start.inMilliseconds, s.text)), [
        (600000, 'One.'),
        (603000, 'Two.'),
      ]);
    });

    test('consecutive chunks tile the timeline without overlap', () async {
      final handle = await engine.load('/m.bin');
      backend.result = [raw(0, 299000, 'a'), raw(299000, 400000, 'b')];
      final first = await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 300000,
        language: 'en',
      );
      final second = await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 300000,
        endMs: 480000,
        language: 'en',
      );
      expect(first.last.end, const Duration(milliseconds: 300000));
      expect(second.first.start, const Duration(milliseconds: 300000));
      expect(second.last.end, const Duration(milliseconds: 480000));
    });

    test('progress is reported as 0 to 1', () async {
      backend.progress = [0, 25, 100, 140];
      final handle = await engine.load('/m.bin');
      final seen = <double>[];
      await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
        onProgress: seen.add,
      );
      expect(seen, [0.0, 0.25, 1.0, 1.0]);
    });

    test('threads, GPU and VAD settings reach the backend', () async {
      engine = WhisperTranscriptionEngine(
        backend: backend,
        threads: 3,
        useGpu: false,
        vadModelPath: '/models/silero.bin',
      );
      final handle = await engine.load('/m.bin');
      await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'es',
      );
      expect(backend.loaded.single, '/m.bin gpu=false');
      expect(backend.transcribed.single['threads'], 3);
      expect(backend.transcribed.single['vad'], '/models/silero.bin');
    });

    test('a per-chunk thread count overrides the constructor one for that '
        'chunk only; fullSpeedThreads is the constructor one', () async {
      engine = WhisperTranscriptionEngine(backend: backend, threads: 6);
      expect(engine.fullSpeedThreads, 6);
      final handle = await engine.load('/m.bin');
      for (final threads in [2, null]) {
        await engine.transcribeChunk(
          handle,
          audioPath: '/a.mp3',
          startMs: 0,
          endMs: 1000,
          language: 'es',
          threads: threads,
        );
      }
      expect([for (final t in backend.transcribed) t['threads']], [2, 6]);
    });

    test('fullSpeedThreads is min(4, cores) when threads is 0', () {
      expect(
        WhisperTranscriptionEngine(backend: backend).fullSpeedThreads,
        inInclusiveRange(1, 4),
      );
    });

    test('VAD is off unless a model is given', () async {
      final handle = await engine.load('/m.bin');
      await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'es',
      );
      expect(backend.transcribed.single['vad'], isNull);
    });

    test('an invalid request fails before touching the backend', () async {
      final handle = await engine.load('/m.bin');
      Future<Object?> call({
        String audio = '/a.mp3',
        int start = 0,
        int end = 1000,
        String language = 'en',
      }) => engine.transcribeChunk(
        handle,
        audioPath: audio,
        startMs: start,
        endMs: end,
        language: language,
      );

      await expectFailure(
        call(language: ''),
        TranscriptionFailure.invalidRequest,
      );
      await expectFailure(
        call(language: '  '),
        TranscriptionFailure.invalidRequest,
      );
      await expectFailure(call(audio: ''), TranscriptionFailure.invalidRequest);
      await expectFailure(call(start: -1), TranscriptionFailure.invalidRequest);
      await expectFailure(
        call(start: 1000, end: 1000),
        TranscriptionFailure.invalidRequest,
      );
      await expectFailure(
        call(start: 2000, end: 1000),
        TranscriptionFailure.invalidRequest,
      );
      expect(backend.transcribed, isEmpty);
    });

    test(
      'a second chunk while one runs is refused, the first is unharmed',
      () async {
        backend
          ..gate = Completer<void>()
          ..result = [raw(0, 500, 'done')];
        final handle = await engine.load('/m.bin');
        final first = engine.transcribeChunk(
          handle,
          audioPath: '/a.mp3',
          startMs: 0,
          endMs: 1000,
          language: 'en',
        );
        await expectFailure(
          engine.transcribeChunk(
            handle,
            audioPath: '/a.mp3',
            startMs: 1000,
            endMs: 2000,
            language: 'en',
          ),
          TranscriptionFailure.busy,
        );
        backend.gate!.complete();
        expect((await first).single.text, 'done');
        expect(backend.transcribed, hasLength(1));
      },
    );
  });

  group('cancel', () {
    test('stops the running chunk and reports cancelled', () async {
      backend.gate = Completer<void>();
      final handle = await engine.load('/m.bin');
      final running = engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 300000,
        language: 'en',
      );
      await pumpEventQueue();
      engine.cancel(handle);
      await expectFailure(running, TranscriptionFailure.cancelled);
      expect(backend.cancels, [handle.id]);
    });

    test('does nothing when no chunk is running', () async {
      final handle = await engine.load('/m.bin');
      engine.cancel(handle);
      expect(backend.cancels, isEmpty);
      // ...and does not poison the next chunk.
      backend.result = [raw(0, 100, 'ok')];
      final segments = await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
      );
      expect(segments, hasLength(1));
    });

    test('wins over a chunk that finished at the same time', () async {
      backend
        ..gate = Completer<void>()
        ..cancelEndsTranscription = false
        ..result = [raw(0, 100, 'late')];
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
      // The native side had already finished: the result arrives anyway.
      backend.gate!.complete();
      await expectFailure(running, TranscriptionFailure.cancelled);
    });

    test('the engine is usable for the next chunk afterwards', () async {
      backend.gate = Completer<void>();
      final handle = await engine.load('/m.bin');
      final first = engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
      );
      await pumpEventQueue();
      engine.cancel(handle);
      await expectFailure(first, TranscriptionFailure.cancelled);

      backend
        ..gate = null
        ..result = [raw(0, 500, 'again')];
      final second = await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 1000,
        endMs: 2000,
        language: 'en',
      );
      expect(second.single.text, 'again');
      expect(second.single.start, const Duration(milliseconds: 1000));
    });

    test('a cancelled chunk leaves the other handle alone', () async {
      backend.gate = Completer<void>();
      final a = await engine.load('/a.bin');
      final b = await engine.load('/b.bin');
      final running = engine.transcribeChunk(
        a,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
      );
      await pumpEventQueue();
      engine.cancel(b);
      expect(backend.cancels, isEmpty);
      engine.cancel(a);
      await expectFailure(running, TranscriptionFailure.cancelled);
    });
  });

  group('errors', () {
    test('map to domain failures', () async {
      final handle = await engine.load('/m.bin');
      final cases = {
        WhisperErrorCode.argument: TranscriptionFailure.invalidRequest,
        WhisperErrorCode.model: TranscriptionFailure.modelInvalid,
        WhisperErrorCode.decode: TranscriptionFailure.audioUnreadable,
        WhisperErrorCode.unsupportedFormat:
            TranscriptionFailure.audioUnsupported,
        WhisperErrorCode.engine: TranscriptionFailure.engineFailed,
        WhisperErrorCode.cpuUnsupported: TranscriptionFailure.unsupportedDevice,
        WhisperErrorCode.unavailable: TranscriptionFailure.unsupportedDevice,
        WhisperErrorCode.busy: TranscriptionFailure.busy,
        WhisperErrorCode.cancelled: TranscriptionFailure.cancelled,
      };
      for (final entry in cases.entries) {
        backend.transcribeError = WhisperException(entry.key, 'boom');
        await expectFailure(
          engine.transcribeChunk(
            handle,
            audioPath: '/a.mp3',
            startMs: 0,
            endMs: 1000,
            language: 'en',
          ),
          entry.value,
        );
      }
    });

    test('keep the native message', () async {
      backend.transcribeError = const WhisperException(
        WhisperErrorCode.decode,
        'cannot read audio file: /a.mp3',
      );
      final handle = await engine.load('/m.bin');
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
            (e) => e.message,
            'message',
            'cannot read audio file: /a.mp3',
          ),
        ),
      );
    });

    test('after a failed chunk the next one runs', () async {
      final handle = await engine.load('/m.bin');
      backend.transcribeError = const WhisperException(
        WhisperErrorCode.engine,
        'x',
      );
      await expectFailure(
        engine.transcribeChunk(
          handle,
          audioPath: '/a.mp3',
          startMs: 0,
          endMs: 1000,
          language: 'en',
        ),
        TranscriptionFailure.engineFailed,
      );
      backend
        ..transcribeError = null
        ..result = [raw(0, 10, 'fine')];
      final segments = await engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
      );
      expect(segments.single.text, 'fine');
    });
  });

  group('load, duration and dispose', () {
    test('a below-baseline CPU reports unsupported when loading', () async {
      backend.loadError = const WhisperException(
        WhisperErrorCode.cpuUnsupported,
        'this CPU lacks asimddp, which on-device transcription needs',
      );
      await expectFailure(
        engine.load('/m.bin'),
        TranscriptionFailure.unsupportedDevice,
      );
    });

    test('an empty model path is refused without loading', () async {
      await expectFailure(
        engine.load(' '),
        TranscriptionFailure.invalidRequest,
      );
      expect(backend.loaded, isEmpty);
    });

    test('a model that cannot be loaded gives no handle', () async {
      backend.loadError = const WhisperException(
        WhisperErrorCode.model,
        'bad magic',
      );
      await expectFailure(
        engine.load('/m.bin'),
        TranscriptionFailure.modelInvalid,
      );
    });

    test('a device without the native engine reports unsupported', () async {
      backend.loadError = const WhisperException(
        WhisperErrorCode.unavailable,
        'no library',
      );
      await expectFailure(
        engine.load('/m.bin'),
        TranscriptionFailure.unsupportedDevice,
      );
    });

    test('each load gets its own handle', () async {
      final a = await engine.load('/a.bin');
      final b = await engine.load('/b.bin');
      expect(a.id, isNot(b.id));
      expect(b.modelPath, '/b.bin');
    });

    test(
      'a disposed handle is invalid, and disposing twice is harmless',
      () async {
        final handle = await engine.load('/m.bin');
        await engine.dispose(handle);
        await engine.dispose(handle);
        expect(backend.disposed, [handle.id]);
        await expectFailure(
          engine.transcribeChunk(
            handle,
            audioPath: '/a.mp3',
            startMs: 0,
            endMs: 1000,
            language: 'en',
          ),
          TranscriptionFailure.invalidHandle,
        );
      },
    );

    test('disposing during a chunk ends the chunk as cancelled', () async {
      backend.gate = Completer<void>();
      final handle = await engine.load('/m.bin');
      final running = engine.transcribeChunk(
        handle,
        audioPath: '/a.mp3',
        startMs: 0,
        endMs: 1000,
        language: 'en',
      );
      await pumpEventQueue();
      final outcome = expectFailure(running, TranscriptionFailure.cancelled);
      await engine.dispose(handle);
      await outcome;
    });

    test(
      'audioDurationMs answers the backend\'s and maps its errors',
      () async {
        backend.duration = 3723000;
        expect(await engine.audioDurationMs('/a.mp3'), 3723000);
        backend.durationError = const WhisperException(
          WhisperErrorCode.unsupportedFormat,
          'ogg',
        );
        await expectFailure(
          engine.audioDurationMs('/a.ogg'),
          TranscriptionFailure.audioUnsupported,
        );
      },
    );
  });

  test(
    'an invalid-handle failure of the backend maps to invalidHandle',
    () async {
      backend.transcribeError = const WhisperException(
        WhisperErrorCode.invalidHandle,
        'the model was disposed',
      );
      final handle = await engine.load('/m.bin');
      await expectFailure(
        engine.transcribeChunk(
          handle,
          audioPath: '/a.mp3',
          startMs: 0,
          endMs: 1000,
          language: 'en',
        ),
        TranscriptionFailure.invalidHandle,
      );
    },
  );

  group('HandleTable (monotonic handle ids)', () {
    test(
      'an address reused after a free gets a new id; the old id is stale',
      () {
        final table = HandleTable();
        final first = table.register(0x1000);
        table.remove(first);
        final second = table.register(
          0x1000,
        ); // the allocator reused the address
        expect(second, isNot(first));
        expect(table.addressOf(second), 0x1000);
        expect(
          () => table.addressOf(first),
          throwsA(
            isA<WhisperException>().having(
              (e) => e.code,
              'code',
              WhisperErrorCode.invalidHandle,
            ),
          ),
        );
        expect(table.addressOrNull(first), isNull);
        expect(
          () => table.beginOperation(first),
          throwsA(isA<WhisperException>()),
        );
      },
    );

    test('ids are never reused', () {
      final table = HandleTable();
      final ids = <int>{};
      for (var i = 0; i < 50; i++) {
        final id = table.register(0x2000);
        expect(ids.add(id), isTrue);
        table.remove(id);
      }
    });

    test('operation ids are unique, non-zero and end with the call', () {
      final table = HandleTable();
      final h = table.register(0x3000);
      final a = table.beginOperation(h);
      expect(a, isNot(0));
      expect(table.activeOperations(h), {a});
      table.endOperation(h, a);
      expect(table.activeOperations(h), isEmpty);
      final b = table.beginOperation(h);
      expect(b, isNot(a));
      table.remove(h);
      expect(table.activeOperations(h), isEmpty);
    });
  });

  group('WorkerReplies (ordered worker protocol)', () {
    test('an exit right after the result is not a failure', () async {
      final replies = WorkerReplies<int>();
      replies.receive(['done', 7]);
      replies.receive(null); // the VM's exit notice
      expect(await replies.future, 7);
    });

    test('an exit right after an error keeps that error', () async {
      final replies = WorkerReplies<int>();
      replies.receive(['error', WhisperErrorCode.decode.index, 'bad file']);
      replies.receive(null);
      await expectLater(
        replies.future,
        throwsA(
          isA<WhisperException>()
              .having((e) => e.code, 'code', WhisperErrorCode.decode)
              .having((e) => e.message, 'message', 'bad file'),
        ),
      );
    });

    test('an exit without a result is the worker failing', () async {
      final replies = WorkerReplies<int>();
      replies.receive(null);
      await expectLater(
        replies.future,
        throwsA(
          isA<WhisperException>().having(
            (e) => e.code,
            'code',
            WhisperErrorCode.engine,
          ),
        ),
      );
    });

    test('progress values go to the listener, not the outcome', () async {
      final seen = <Object?>[];
      final replies = WorkerReplies<int>(onMessage: seen.add);
      replies.receive(10);
      replies.receive(100);
      replies.receive(['done', 1]);
      expect(await replies.future, 1);
      expect(seen, [10, 100]);
    });
  });

  group('InFlight (native dispose ordering)', () {
    final log = <String>[];
    Future<void> dispose(InFlight f) => f.disposeHandle(
      1,
      cancel: () => log.add('cancel'),
      free: () async => log.add('free'),
    );
    setUp(log.clear);

    test(
      'free waits for a transcription started just before dispose',
      () async {
        final inFlight = InFlight();
        final run = Completer<void>();
        inFlight.track(1, run.future.whenComplete(() => log.add('done')));
        final disposed = dispose(inFlight);
        await Future<void>.delayed(Duration.zero);
        expect(log, ['cancel']);
        run.complete();
        await disposed;
        expect(log, ['cancel', 'done', 'free']);
      },
    );

    test('free runs at once with nothing in flight', () async {
      await dispose(InFlight());
      expect(log, ['cancel', 'free']);
    });

    test('a failed transcription does not block the free', () async {
      final inFlight = InFlight();
      final run = Completer<void>();
      final tracked = inFlight.track(1, run.future);
      final disposed = dispose(inFlight);
      run.completeError(StateError('boom'));
      await expectLater(tracked, throwsStateError);
      await disposed;
      expect(log, ['cancel', 'free']);
    });

    test(
      'nothing is retained after many track/complete/dispose cycles',
      () async {
        final inFlight = InFlight();
        for (var h = 1; h <= 100; h++) {
          final run = Completer<void>();
          inFlight.track(h, run.future);
          run.complete();
          await Future<void>.delayed(Duration.zero);
          await inFlight.disposeHandle(h, cancel: () {}, free: () async {});
        }
        expect(inFlight.trackedHandleCount, 0);
      },
    );

    test('an entry is dropped once its last call completes', () async {
      final inFlight = InFlight();
      final run = Completer<void>();
      inFlight.track(7, run.future);
      expect(inFlight.trackedHandleCount, 1);
      run.complete();
      await Future<void>.delayed(Duration.zero);
      expect(inFlight.trackedHandleCount, 0);
    });

    test('dispose with nothing tracked leaves no entry', () async {
      final inFlight = InFlight();
      await dispose(inFlight);
      expect(inFlight.trackedHandleCount, 0);
    });
  });
}
