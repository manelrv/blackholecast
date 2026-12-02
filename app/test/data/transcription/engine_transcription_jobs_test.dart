import 'dart:async';

import 'package:blackholecast/data/transcription/engine_transcription_jobs.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcription_engine.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_transcription_foreground.dart';
import '../../support/fake_transcription_speed_store.dart';
import '../../support/fake_episode_transcripts.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_model_manager.dart';
import '../../support/fake_thermal_monitor.dart';
import '../../support/fake_transcription_engine.dart';

class _GatedSpeedStore extends FakeTranscriptionSpeedStore {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<double> record(TranscriptionModelId id, double sample) async {
    entered.complete();
    await release.future;
    return super.record(id, sample);
  }
}

/// A [Timer] the test fires by hand.
class _FakeTimer implements Timer {
  _FakeTimer(this.duration, this._callback);

  final Duration duration;
  final void Function() _callback;
  var fired = false;
  var cancelled = false;

  void fire() {
    fired = true;
    _callback();
  }

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !fired && !cancelled;

  @override
  int get tick => fired ? 1 : 0;
}

/// T4 (S3, S4, S7, S9): the job runner, over the fake engine, model manager,
/// transcripts store and thermal monitor.
final _feed = Uri.parse('https://feed.example.com/rss');
const _chunk = 5 * 60 * 1000;

Episode _episode(String guid) => Episode(
  guid: guid,
  title: 'Episode $guid',
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/$guid.mp3')),
);

final _epoch = DateTime.utc(2026, 11, 30, 10);

void main() {
  late FakeTranscriptionEngine engine;
  late FakeModelManager models;
  late FakeLocalEpisodeFiles files;
  late FakeEpisodeTranscripts transcripts;
  late FakeThermalMonitor thermal;
  late FakeTranscriptionForeground foreground;
  late FakeTranscriptionSpeedStore speed;
  late DateTime clock;
  late EngineTranscriptionJobs jobs;
  late List<String> logs;
  late List<_FakeTimer> timers;

  setUp(() {
    logs = [];
    timers = [];
    engine = FakeTranscriptionEngine(); // 20 minutes: four chunks
    models = FakeModelManager()
      ..paths[TranscriptionModelId.standard] = '/models/small.bin'
      ..paths[TranscriptionModelId.best] = '/models/large.bin';
    files = FakeLocalEpisodeFiles({
      (_feed, 'g1'): '/downloads/g1.mp3',
      (_feed, 'g2'): '/downloads/g2.mp3',
    });
    transcripts = FakeEpisodeTranscripts();
    thermal = FakeThermalMonitor();
    foreground = FakeTranscriptionForeground();
    speed = FakeTranscriptionSpeedStore();
    clock = DateTime.utc(2026, 11, 30, 10);
    jobs = EngineTranscriptionJobs(
      engine: engine,
      models: models,
      files: files,
      transcripts: transcripts,
      thermal: thermal,
      foreground: foreground,
      speed: speed,
      elapsed: () => clock.difference(_epoch),
      log: logs.add,
      timer: (d, f) {
        final t = _FakeTimer(d, f);
        timers.add(t);
        return t;
      },
    );
  });

  tearDown(() => jobs.dispose());

  test(
    'cancel during the final speed write does not save a transcript',
    () async {
      final store = _GatedSpeedStore();
      engine.durationMs = _chunk;
      final runner = EngineTranscriptionJobs(
        engine: engine,
        models: models,
        files: files,
        transcripts: transcripts,
        thermal: thermal,
        foreground: foreground,
        speed: store,
        elapsed: () => clock.difference(_epoch),
        log: logs.add,
      );
      engine.segmentsFor = (_) {
        clock = clock.add(const Duration(seconds: 1));
        return const [
          TranscriptSegment(
            start: Duration.zero,
            end: Duration(seconds: 1),
            text: 'Speech',
          ),
        ];
      };

      try {
        expect(
          await runner.start(
            _feed,
            _episode('g1'),
            modelId: TranscriptionModelId.standard,
            language: 'es',
          ),
          TranscriptionStart.started,
        );
        await store.entered.future.timeout(const Duration(seconds: 2));
        final cancelled = runner.cancel(_feed, 'g1');
        store.release.complete();
        await cancelled;
        expect(transcripts.generatedSaves, 0);
        expect(runner.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.idle);
        expect(engine.liveHandles, 0);
      } finally {
        if (!store.release.isCompleted) store.release.complete();
        await runner.dispose();
      }
    },
  );

  Future<TranscriptionStart> start(
    String guid, {
    TranscriptionModelId model = TranscriptionModelId.standard,
    String language = 'es',
  }) => jobs.start(_feed, _episode(guid), modelId: model, language: language);

  Stream<TranscriptionJobState> states(String guid) => jobs.watch(_feed, guid);

  Future<TranscriptionJobState> until(
    String guid,
    bool Function(TranscriptionJobState s) test,
  ) => states(guid).firstWhere(test).timeout(const Duration(seconds: 10));

  /// Waits until the engine was asked for [n] chunks.
  Future<void> chunksStarted(int n) async {
    for (var i = 0; i < 10000 && engine.chunks.length < n; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(engine.chunks.length, greaterThanOrEqualTo(n));
  }

  Future<TranscriptionJobState> finished(String guid) => until(
    guid,
    (s) =>
        s.phase == TranscriptionJobPhase.done ||
        s.phase == TranscriptionJobPhase.failed,
  );

  /// Records every state of [guid] from now on.
  List<TranscriptionJobState> record(String guid) {
    final seen = <TranscriptionJobState>[];
    final sub = states(guid).listen(seen.add);
    addTearDown(sub.cancel);
    return seen;
  }

  test('runs the episode chunk by chunk with the planned 5-minute chunks, in '
      'the chosen language, on the downloaded file', () async {
    expect(await start('g1'), TranscriptionStart.started);
    expect((await finished('g1')).phase, TranscriptionJobPhase.done);
    expect([
      for (final c in engine.chunks) (c.startMs, c.endMs),
    ], planTranscriptionChunks(engine.durationMs));
    expect(engine.chunks.length, 4);
    expect({for (final c in engine.chunks) c.language}, {'es'});
    expect({for (final c in engine.chunks) c.audioPath}, {'/downloads/g1.mp3'});
  });

  test('a short tail joins the last chunk, as planned', () async {
    engine.durationMs = 2 * _chunk + 10 * 1000;
    await start('g1');
    await finished('g1');
    expect(
      [for (final c in engine.chunks) (c.startMs, c.endMs)],
      [(0, _chunk), (_chunk, 2 * _chunk + 10 * 1000)],
    );
  });

  test('the language and the model of the job go with the saved transcript '
      '(transcripts-more S4)', () async {
    await start('g1', model: TranscriptionModelId.best, language: 'ca');
    await finished('g1');
    expect(transcripts.generatedMeta['g1'], ('ca', 'best'));
  });

  test('the segments keep their absolute times, in order, and are what '
      'is saved', () async {
    await start('g1');
    await finished('g1');
    final saved = transcripts.generated['g1']!;
    expect(
      [for (final s in saved) s.start.inMilliseconds],
      [0, _chunk, 2 * _chunk, 3 * _chunk],
    );
    expect(saved.last.end, const Duration(minutes: 20));
    expect(saved.map((s) => s.text), [
      'text 0-300000',
      'text 300000-600000',
      'text 600000-900000',
      'text 900000-1200000',
    ]);
    expect(transcripts.generatedSaves, 1);
  });

  test('loads the model once for the job, from the model manager, and frees '
      'it at the end', () async {
    await start('g1', model: TranscriptionModelId.best);
    await finished('g1');
    expect(engine.loads, ['/models/large.bin']);
    expect(engine.disposed.length, 1);
    expect(engine.liveHandles, 0);
    expect({for (final c in engine.chunks) c.handle.id}, {1});
  });

  test('progress is over the whole episode, with chunk i of n', () async {
    final seen = record('g1');
    await start('g1');
    await finished('g1');
    // First the preparing state (model loading), with no chunk yet.
    expect(
      seen.firstWhere((s) => s.phase == TranscriptionJobPhase.running),
      const TranscriptionJobState.running(progress: 0, chunk: 0, chunkCount: 0),
    );
    final running = seen
        .where(
          (s) => s.phase == TranscriptionJobPhase.running && s.chunkCount > 0,
        )
        .toList();
    expect(running.first.chunk, 1);
    expect(running.first.chunkCount, 4);
    expect(running.first.progress, 0);
    // The fake reports 0, 0.5 and 1 per chunk: chunk 2 at half is 3/8.
    expect(
      running.any((s) => s.chunk == 2 && (s.progress - 0.375).abs() < 1e-9),
      isTrue,
    );
    final progresses = [for (final s in running) s.progress];
    expect(progresses, orderedEquals([...progresses]..sort()));
    expect(running.last.chunk, 4);
    expect(running.last.progress, 1);
    expect(seen.last, const TranscriptionJobState.done());
  });

  test(
    'the estimate comes from the measured speed and shrinks with it',
    () async {
      // Each chunk takes one minute of wall time for five minutes of audio:
      // five times faster than real time.
      engine.segmentsFor = (call) {
        clock = clock.add(const Duration(minutes: 1));
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't',
          ),
        ];
      };
      final seen = record('g1');
      await start('g1');
      await finished('g1');
      // No measurement yet in the first chunk.
      final first = seen.firstWhere(
        (s) => s.phase == TranscriptionJobPhase.running,
      );
      expect(first.remaining, isNull);
      // At the start of chunk 2: 5 min done in 1 min, 15 min left at 5x.
      final second = seen.firstWhere(
        (s) => s.phase == TranscriptionJobPhase.running && s.chunk == 2,
      );
      expect(second.remaining, const Duration(minutes: 3));
      final third = seen.firstWhere(
        (s) => s.phase == TranscriptionJobPhase.running && s.chunk == 3,
      );
      expect(third.remaining, const Duration(minutes: 2));
      final last = seen.lastWhere(
        (s) => s.phase == TranscriptionJobPhase.running,
      );
      expect(last.remaining, Duration.zero);
    },
  );

  group('thermal pause (S9)', () {
    /// After chunk [index] (0-based) answers, the device is [level].
    void heatAfter(int index, ThermalLevel level) {
      engine.segmentsFor = (call) {
        if (call.startMs == index * _chunk) thermal.setSilently(level);
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 'text ${call.startMs}',
          ),
        ];
      };
    }

    test('serious pauses before the next chunk; fair resumes with that '
        'chunk and nothing done is lost', () async {
      heatAfter(1, ThermalLevel.serious);
      await start('g1');
      final paused = await until(
        'g1',
        (s) => s.phase == TranscriptionJobPhase.pausedHot,
      );
      expect(paused.chunk, 3);
      expect(paused.chunkCount, 4);
      expect(paused.progress, 0.5);
      expect(engine.chunks.length, 2);
      // Still hot: it stays paused however long it waits.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.pausedHot);
      expect(engine.chunks.length, 2);
      expect(jobs.active, (feedUrl: _feed, guid: 'g1'));

      thermal.set(ThermalLevel.fair);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(
        [for (final c in engine.chunks) c.startMs],
        [0, _chunk, 2 * _chunk, 3 * _chunk],
      );
      expect(transcripts.generated['g1']!.length, 4);
    });

    test('critical pauses too, and a notification at serious keeps it '
        'paused until nominal', () async {
      heatAfter(0, ThermalLevel.critical);
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      thermal.set(ThermalLevel.serious);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.pausedHot);
      thermal.set(ThermalLevel.nominal);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
    });

    test('the pause is also left when the poll finds it cool, with no '
        'notification', () async {
      heatAfter(0, ThermalLevel.serious);
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      thermal.setSilently(ThermalLevel.fair);
      // A poll tick is an event of the watch stream.
      thermal.set(ThermalLevel.fair);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
    });

    test('hot before the first chunk: paused with nothing run', () async {
      thermal.level = ThermalLevel.critical;
      await start('g1');
      final paused = await until(
        'g1',
        (s) => s.phase == TranscriptionJobPhase.pausedHot,
      );
      expect(paused.chunk, 1);
      expect(paused.progress, 0);
      expect(engine.chunks, isEmpty);
      thermal.set(ThermalLevel.nominal);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
    });

    for (final level in [
      ThermalLevel.unknown,
      ThermalLevel.nominal,
      ThermalLevel.fair,
    ]) {
      test('$level never pauses', () async {
        thermal.level = level;
        final seen = record('g1');
        await start('g1');
        await finished('g1');
        expect(
          seen.where((s) => s.phase == TranscriptionJobPhase.pausedHot),
          isEmpty,
        );
      });
    }

    test('the time paused does not count in the speed estimate', () async {
      engine.segmentsFor = (call) {
        clock = clock.add(const Duration(minutes: 1));
        if (call.startMs == 0) thermal.setSilently(ThermalLevel.serious);
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't',
          ),
        ];
      };
      final seen = record('g1');
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      clock = clock.add(const Duration(hours: 2)); // a long pause
      thermal.set(ThermalLevel.nominal);
      await finished('g1');
      final second = seen.firstWhere(
        (s) => s.phase == TranscriptionJobPhase.running && s.chunk == 2,
      );
      expect(second.remaining, const Duration(minutes: 3));
    });
  });

  group('measured speed (android-transcription T3)', () {
    /// Every chunk takes [wall] of wall time on the fake clock.
    void chunksTake(Duration wall) {
      engine.segmentsFor = (call) {
        clock = clock.add(wall);
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't${call.startMs}',
          ),
        ];
      };
    }

    test('every finished chunk records its real-time factor (processing '
        'ms / audio ms) for the model of the job', () async {
      chunksTake(const Duration(milliseconds: 455077));
      await start('g1', model: TranscriptionModelId.best);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(speed.records.length, 4);
      for (final (id, sample) in speed.records) {
        expect(id, TranscriptionModelId.best);
        expect(sample, closeTo(455077 / _chunk, 1e-9));
      }
      expect(speed.factors.keys, [TranscriptionModelId.best]);
    });

    test('a chunk run at a throttled level is not recorded', () async {
      thermal.level = ThermalLevel.fair;
      chunksTake(const Duration(minutes: 1));
      await start('g1');
      var end = false;
      final done = finished('g1').whenComplete(() => end = true);
      while (!end) {
        for (final t in timers.where((t) => t.isActive)) {
          clock = clock.add(t.duration);
          t.fire();
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect((await done).phase, TranscriptionJobPhase.done);
      expect(speed.records, isEmpty);
    });

    test('a failed chunk records nothing', () async {
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.audioUnreadable,
      );
      await start('g1');
      expect((await finished('g1')).phase, TranscriptionJobPhase.failed);
      expect(speed.records, isEmpty);
    });

    test('a chunk with an absurd factor (above 50) is not recorded', () async {
      chunksTake(const Duration(hours: 6)); // 72x over 5 minutes of audio
      await start('g1');
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(speed.records, isEmpty);
      expect(speed.factors, isEmpty);
    });

    group('the estimate follows the live pace (S4)', () {
      /// Every progress report after the first moves the clock by [step]; the
      /// first chunk reports 0, 0.5 and 1, so at 0.5 (150 s of audio) the job
      /// has worked [step] and at 1 it has worked 2 x [step].
      List<TranscriptionJobState> runWith(Duration step) {
        speed.factors[TranscriptionModelId.standard] = 1.0;
        engine.onChunkProgress = (p) {
          if (p > 0) clock = clock.add(step);
        };
        return record('g1');
      }

      TranscriptionJobState halfOfFirstChunk(
        List<TranscriptionJobState> seen,
      ) => seen.firstWhere(
        (s) =>
            s.phase == TranscriptionJobPhase.running &&
            (s.progress - 0.125).abs() < 1e-9,
      );

      test('slower than measured: 1.0 stored, running at 2.0 grows the '
          'estimate to the live pace once 60 s of audio are done', () async {
        final seen = runWith(const Duration(seconds: 300));
        await start('g1');
        await finished('g1');
        // 150 s of audio took 300 s: 1050 s left at 2.0, not at 1.0.
        expect(halfOfFirstChunk(seen).remaining, const Duration(seconds: 2100));
      });

      test('as measured: a pace within 25 % keeps the stored factor, so the '
          'estimate stays steady', () async {
        final seen = runWith(const Duration(seconds: 165)); // 1.1
        await start('g1');
        await finished('g1');
        expect(halfOfFirstChunk(seen).remaining, const Duration(seconds: 1050));
      });

      test('before 60 s of audio the stored factor answers, whatever the '
          'pace', () async {
        engine.durationMs = 10 * 1000 * 5; // one chunk of 50 s
        final seen = runWith(const Duration(hours: 1));
        await start('g1');
        await finished('g1');
        final half = seen.firstWhere(
          (s) => s.phase == TranscriptionJobPhase.running && s.progress == 0.5,
        );
        expect(half.remaining, const Duration(seconds: 25));
      });
    });

    test('the estimate uses the stored factor when there is one', () async {
      speed.factors[TranscriptionModelId.standard] = 1.52;
      engine.gate = Completer<void>();
      final seen = record('g1');
      await start('g1');
      await chunksStarted(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Chunk 1 just began, nothing measured in this job yet: the stored
      // factor answers for the whole 20 minutes of audio.
      final first = seen.lastWhere(
        (s) => s.phase == TranscriptionJobPhase.running && s.chunk == 1,
      );
      expect(
        first.remaining,
        Duration(milliseconds: (20 * 60 * 1000 * 1.52).round()),
      );
      engine.gate!.complete();
      await finished('g1');
    });

    test('without a stored factor the estimate is what it was (none before '
        'any time has passed)', () async {
      engine.gate = Completer<void>();
      final seen = record('g1');
      await start('g1');
      await chunksStarted(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        seen
            .where((s) => s.phase == TranscriptionJobPhase.running)
            .every((s) => s.remaining == null),
        isTrue,
      );
      engine.gate!.complete();
      await finished('g1');
    });
  });

  group('adaptive throttling (S9: fair runs slower with gaps, before it '
      'gets hot)', () {
    const minute = Duration(minutes: 1);

    /// Every chunk takes [wall] of wall time on the fake clock.
    void chunksTake(Duration wall) {
      engine.segmentsFor = (call) {
        clock = clock.add(wall);
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't${call.startMs}',
          ),
        ];
      };
    }

    Future<void> armed(int n) async {
      for (var i = 0; i < 10000 && timers.length < n; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(timers.length, greaterThanOrEqualTo(n));
    }

    /// Lets every gap pass (the clock moves with it) until the job ends.
    Future<TranscriptionJobState> throughGaps(String guid) async {
      var end = false;
      final done = finished(guid).whenComplete(() => end = true);
      while (!end) {
        for (final t in timers.where((t) => t.isActive)) {
          clock = clock.add(t.duration);
          t.fire();
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      return done;
    }

    test('nominal: full speed, no engine override and no gap', () async {
      chunksTake(minute);
      await start('g1');
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect({for (final c in engine.chunks) c.threads}, {null});
      expect(timers, isEmpty);
    });

    test('unknown never throttles either', () async {
      thermal.level = ThermalLevel.unknown;
      await start('g1');
      await finished('g1');
      expect({for (final c in engine.chunks) c.threads}, {null});
      expect(timers, isEmpty);
    });

    test('fair: half the threads reach the engine and a gap as long as the '
        'chunk follows each chunk but the last', () async {
      thermal.level = ThermalLevel.fair;
      chunksTake(const Duration(minutes: 2));
      await start('g1');
      await armed(1);
      expect(engine.chunks.length, 1);
      expect(engine.chunks.single.threads, 2);
      expect(timers.single.duration, const Duration(minutes: 2));
      // The gap: no new chunk, and the state is still running (throttled).
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.chunks.length, 1);
      final during = jobs.stateOf(_feed, 'g1');
      expect(during.phase, TranscriptionJobPhase.running);
      expect(during.throttled, isTrue);

      expect((await throughGaps('g1')).phase, TranscriptionJobPhase.done);
      expect({for (final c in engine.chunks) c.threads}, {2});
      expect(timers.length, 3, reason: 'four chunks, a gap after each of 3');
      expect(
        timers.every((t) => t.duration == const Duration(minutes: 2)),
        isTrue,
      );
      expect(transcripts.generated['g1']!.length, 4);
    });

    test(
      'threads follow the engine: 6 at full speed give 3, 1 stays 1',
      () async {
        thermal.level = ThermalLevel.fair;
        engine.fullSpeedThreads = 6;
        await start('g1');
        await throughGaps('g1');
        expect({for (final c in engine.chunks) c.threads}, {3});

        engine.chunks.clear();
        engine.fullSpeedThreads = 1;
        await start('g2');
        await throughGaps('g2');
        expect({for (final c in engine.chunks) c.threads}, {1});
      },
    );

    test('not throttled while nominal, throttled from the chunk after the '
        'phone gets to fair', () async {
      engine.segmentsFor = (call) {
        clock = clock.add(minute);
        if (call.startMs == 0) thermal.setSilently(ThermalLevel.fair);
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't',
          ),
        ];
      };
      final seen = record('g1');
      await start('g1');
      await throughGaps('g1');
      expect([for (final c in engine.chunks) c.threads], [null, 2, 2, 2]);
      expect(
        seen
            .where(
              (s) => s.chunk == 1 && s.phase == TranscriptionJobPhase.running,
            )
            .every((s) => !s.throttled),
        isTrue,
      );
      expect(seen.where((s) => s.chunk == 2).every((s) => s.throttled), isTrue);
      expect(
        timers.length,
        2,
        reason:
            'chunk 1 ran nominal (the gap follows the level read before '
            'its chunk): only chunks 2 and 3 leave one',
      );
    });

    test('serious pauses; at fair it goes on at the reduced pace', () async {
      engine.segmentsFor = (call) {
        clock = clock.add(minute);
        if (call.startMs == _chunk) {
          thermal.setSilently(ThermalLevel.serious);
        }
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't',
          ),
        ];
      };
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      expect(engine.chunks.length, 2);
      thermal.set(ThermalLevel.fair);
      expect((await throughGaps('g1')).phase, TranscriptionJobPhase.done);
      expect([for (final c in engine.chunks) c.threads], [null, null, 2, 2]);
      expect(timers.length, 1, reason: 'only chunk 3 has a gap after it');
    });

    test('the estimate counts the gaps: wall time, not working time', () async {
      thermal.level = ThermalLevel.fair;
      chunksTake(minute);
      final seen = record('g1');
      await start('g1');
      await throughGaps('g1');
      final second = seen.firstWhere(
        (s) => s.phase == TranscriptionJobPhase.running && s.chunk == 2,
      );
      // 5 of 20 audio minutes took 1 min of work + 1 min of gap.
      expect(second.remaining, const Duration(minutes: 6));
    });

    test(
      'cancel during a gap discards everything and drops the timer',
      () async {
        thermal.level = ThermalLevel.fair;
        chunksTake(minute);
        await start('g1');
        await armed(1);
        await jobs.cancel(_feed, 'g1');
        expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
        expect(timers.single.cancelled, isTrue);
        expect(transcripts.generatedSaves, 0);
        expect(engine.chunks.length, 1);
        expect(jobs.active, isNull);
      },
    );

    test('background during a gap pauses: no chunk runs, even when the gap '
        'ends; the foreground goes on', () async {
      thermal.level = ThermalLevel.fair;
      chunksTake(minute);
      await start('g1');
      await armed(1);
      foreground.set(false);
      await until(
        'g1',
        (s) => s.phase == TranscriptionJobPhase.pausedBackground,
      );
      timers.single.fire();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.chunks.length, 1);
      expect(
        jobs.stateOf(_feed, 'g1').phase,
        TranscriptionJobPhase.pausedBackground,
      );
      foreground.set(true);
      expect((await throughGaps('g1')).phase, TranscriptionJobPhase.done);
      expect(transcripts.generated['g1']!.length, 4);
    });

    test(
      'the device log has the level, threads and gap of each chunk',
      () async {
        thermal.level = ThermalLevel.fair;
        chunksTake(minute);
        await start('g1');
        await throughGaps('g1');
        expect(
          logs,
          containsAllInOrder([
            allOf(
              contains('chunk 1/4'),
              contains('level=fair'),
              contains('threads=2'),
              contains('start'),
            ),
            allOf(contains('chunk 1/4'), contains('gap=60000 ms')),
            allOf(contains('chunk 2/4'), contains('level=fair')),
          ]),
        );
      },
    );
  });

  group('the app leaves the foreground (S3: GPU work is refused in the '
      'background)', () {
    bool isPausedBg(TranscriptionJobState s) =>
        s.phase == TranscriptionJobPhase.pausedBackground;

    test('background during a chunk: the chunk is cancelled (not a user '
        'cancel), the job is paused, and the foreground reloads the engine '
        'and retries that chunk; every segment is saved once', () async {
      engine.gate = Completer<void>();
      final seen = record('g1');
      await start('g1');
      await chunksStarted(1);
      foreground.set(false);
      final paused = await until('g1', isPausedBg);
      expect(paused.chunk, 1);
      expect(engine.cancelled.length, 1);
      expect(jobs.active, (feedUrl: _feed, guid: 'g1'));
      expect(paused.isActive, isTrue);
      // Nothing is reloaded or retried while in the background.
      engine.gate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.loads.length, 1);
      expect(engine.chunks.length, 1);
      expect(
        jobs.stateOf(_feed, 'g1').phase,
        TranscriptionJobPhase.pausedBackground,
      );

      foreground.set(true);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.loads.length, 2);
      expect(engine.disposed.length, 2); // the old one at once, the new at end
      expect(engine.disposed.first.id, 1);
      expect(engine.chunks[1].handle.id, 2);
      expect(
        [for (final c in engine.chunks) c.startMs],
        [0, 0, _chunk, 2 * _chunk, 3 * _chunk],
      );
      expect(
        [for (final s in transcripts.generated['g1']!) s.start.inMilliseconds],
        [0, _chunk, 2 * _chunk, 3 * _chunk],
      );
      expect(
        seen.where((s) => s.phase == TranscriptionJobPhase.idle).length,
        lessThanOrEqualTo(1), // the initial state only
      );
      expect(
        seen.where((s) => s.phase == TranscriptionJobPhase.failed),
        isEmpty,
      );
    });

    test('inactive alone is not a background: only the foreground signal '
        'decides (the signal itself is tested with the lifecycle)', () async {
      await start('g1');
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.loads.length, 1);
    });

    test('in the background before a chunk: it waits, then goes on', () async {
      foreground.setSilently(false);
      await start('g1');
      await until('g1', isPausedBg);
      expect(engine.chunks, isEmpty);
      foreground.set(true);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.chunks.length, 4);
    });

    test('between chunks: the finished chunks are kept and nothing is '
        'cancelled', () async {
      engine.segmentsFor = (call) {
        if (call.startMs == _chunk) foreground.setSilently(false);
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't${call.startMs}',
          ),
        ];
      };
      await start('g1');
      final paused = await until('g1', isPausedBg);
      expect(paused.chunk, 3);
      expect(engine.cancelled, isEmpty);
      foreground.set(true);
      await finished('g1');
      expect(transcripts.generated['g1']!.length, 4);
    });

    test('an engineFailed while in the background (the abort landed before '
        'the lifecycle event) pauses instead of failing', () async {
      engine.gate = Completer<void>();
      await start('g1');
      await chunksStarted(1);
      foreground.setSilently(false);
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.engineFailed,
        'whisper_full failed',
      );
      engine.chunkErrorTimes = 1;
      engine.gate!.complete();
      await until('g1', isPausedBg);
      expect(engine.cancelled, isEmpty);
      foreground.set(true);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.loads.length, 2);
      expect(transcripts.generated['g1']!.length, 4);
    });

    test('an engineFailed in the foreground reloads the engine and retries '
        'the chunk once; if that works the job completes', () async {
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.engineFailed,
      );
      engine.chunkErrorTimes = 1;
      expect((await start('g1')), TranscriptionStart.started);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.loads.length, 2);
      expect(engine.chunks.length, 5);
      expect(transcripts.generated['g1']!.length, 4);
    });

    test('an engineFailed again after the one retry fails the job and saves '
        'nothing', () async {
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.engineFailed,
      );
      await start('g1');
      final end = await finished('g1');
      expect(end.phase, TranscriptionJobPhase.failed);
      expect(end.failure, TranscriptionJobFailure.engineFailed);
      expect(engine.loads.length, 2);
      expect(engine.chunks.length, 2);
      expect(transcripts.generated, isEmpty);
      expect(engine.liveHandles, 0);
    });

    test('hot and background together: it waits for both, the foreground '
        'first, then for cool', () async {
      thermal.level = ThermalLevel.serious;
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      foreground.set(false);
      await until('g1', isPausedBg);
      thermal.set(ThermalLevel.nominal); // cool, but still in the background
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.chunks, isEmpty);
      expect(
        jobs.stateOf(_feed, 'g1').phase,
        TranscriptionJobPhase.pausedBackground,
      );

      thermal.setSilently(ThermalLevel.serious); // hot again on return
      foreground.set(true);
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      expect(engine.chunks, isEmpty);
      thermal.set(ThermalLevel.fair);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
    });

    test('cancel while paused in the background discards everything and '
        'frees the engine', () async {
      engine.gate = Completer<void>();
      await start('g1');
      await chunksStarted(1);
      foreground.set(false);
      await until('g1', isPausedBg);
      await jobs.cancel(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
      expect(jobs.active, isNull);
      expect(transcripts.generated, isEmpty);
      expect(engine.liveHandles, 0);
      foreground.set(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.loads.length, 1);
    });

    test('a user cancel mid-chunk is still a discard, not a pause', () async {
      engine.gate = Completer<void>();
      await start('g1');
      await chunksStarted(1);
      await jobs.cancel(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
      expect(engine.loads.length, 1);
    });
  });

  group('cancel (S7)', () {
    test('mid-chunk: stops the engine now, saves nothing, back to idle and '
        'frees the model', () async {
      engine.gate = Completer<void>();
      await start('g1');
      await chunksStarted(1);
      await jobs.cancel(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
      expect(jobs.active, isNull);
      expect(engine.cancelled.length, 1);
      expect(engine.liveHandles, 0);
      expect(engine.chunks.length, 1);
      expect(transcripts.generatedSaves, 0);
      expect(transcripts.generated, isEmpty);
    });

    test('after some chunks: what was done is discarded', () async {
      var chunksDone = 0;
      engine.segmentsFor = (call) {
        chunksDone++;
        if (chunksDone == 2) engine.gate = Completer<void>();
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 't',
          ),
        ];
      };
      await start('g1');
      await chunksStarted(3);
      await jobs.cancel(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.idle);
      expect(transcripts.generatedSaves, 0);
      // A new job starts from the beginning: nothing was kept.
      engine.gate = null;
      engine.chunks.clear();
      await start('g1');
      await finished('g1');
      expect(engine.chunks.first.startMs, 0);
      expect(engine.chunks.length, 4);
    });

    test(
      'a cancel that lands as the last chunk finishes still wins: nothing is '
      'saved',
      () async {
        Future<void>? cancelling;
        engine.segmentsFor = (call) {
          // The chunk is already past its last check when the user cancels.
          if (call.startMs == 3 * _chunk) {
            cancelling = jobs.cancel(_feed, 'g1');
          }
          return [
            TranscriptSegment(
              start: Duration(milliseconds: call.startMs),
              end: Duration(milliseconds: call.endMs),
              text: 't',
            ),
          ];
        };
        await start('g1');
        await until(
          'g1',
          (s) => s.phase == TranscriptionJobPhase.idle && cancelling != null,
        );
        await cancelling;
        expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
        expect(engine.chunks.length, 4);
        expect(transcripts.generatedSaves, 0);
        expect(engine.liveHandles, 0);
      },
    );

    test('while paused for heat: back to idle, nothing saved, no more '
        'chunks', () async {
      thermal.level = ThermalLevel.serious;
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      await jobs.cancel(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.idle);
      expect(engine.liveHandles, 0);
      // Cooling afterwards does not restart anything.
      thermal.set(ThermalLevel.nominal);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.chunks, isEmpty);
      expect(transcripts.generatedSaves, 0);
      expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.idle);
    });

    test('frees the slot: another episode can start', () async {
      engine.gate = Completer<void>();
      await start('g1');
      await chunksStarted(1);
      await jobs.cancel(_feed, 'g1');
      engine.gate = null;
      expect(await start('g2'), TranscriptionStart.started);
      expect((await finished('g2')).phase, TranscriptionJobPhase.done);
    });

    test('with no job it does nothing', () async {
      await jobs.cancel(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
    });

    test('a cancel is not a failure: no failed state is ever shown', () async {
      engine.gate = Completer<void>();
      final seen = record('g1');
      await start('g1');
      await chunksStarted(1);
      await jobs.cancel(_feed, 'g1');
      await Future<void>.delayed(Duration.zero);
      expect(
        seen.where((s) => s.phase == TranscriptionJobPhase.failed),
        isEmpty,
      );
      expect(seen.last.phase, TranscriptionJobPhase.idle);
    });
  });

  group('races and retry budget (maintenance S4)', () {
    test('a background event between the native result and its continuation '
        'discards the chunk, reloads and reruns it after the foreground; '
        'the job is not dropped', () async {
      var fired = false;
      engine.segmentsFor = (call) {
        if (!fired && call.startMs == 0) {
          fired = true;
          foreground.set(false); // delivered before the continuation
        }
        return [
          TranscriptSegment(
            start: Duration(milliseconds: call.startMs),
            end: Duration(milliseconds: call.endMs),
            text: 'text ${call.startMs}',
          ),
        ];
      };
      await start('g1');
      await until(
        'g1',
        (s) => s.phase == TranscriptionJobPhase.pausedBackground,
      );
      expect(engine.chunks.length, 1);
      foreground.set(true);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.loads.length, 2);
      expect(
        [for (final c in engine.chunks) c.startMs],
        [0, 0, _chunk, 2 * _chunk, 3 * _chunk],
      );
      expect(transcripts.generated['g1']!.length, 4);
    });

    test('a cancellation nobody asked for is a failure, not a silent idle; '
        'a user cancel stays idle', () async {
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.cancelled,
      );
      await start('g1');
      final end = await finished('g1');
      expect(end.phase, TranscriptionJobPhase.failed);
      expect(transcripts.generated, isEmpty);
    });

    test('an early abort that lands before the background is noticed does '
        'not spend the chunk retry', () async {
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.engineFailed,
      );
      engine.chunkErrorTimes = 2;
      // Call 1: before the chunk. Call 2: right after the failure, when the
      // app is found in the background.
      thermal.onCurrent = (call) {
        if (call == 2) foreground.set(false);
      };
      await start('g1');
      await until(
        'g1',
        (s) => s.phase == TranscriptionJobPhase.pausedBackground,
      );
      expect(engine.chunks.length, 1);
      foreground.set(true);
      // The retry fails once more (a genuine foreground failure) and is still
      // allowed one retry, which works.
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      expect(engine.chunks.length, 3 + 3);
      expect(transcripts.generated['g1']!.length, 4);
    });

    test('the thermal level is read again after the engine reload, before '
        'inference', () async {
      engine.chunkError = const TranscriptionException(
        TranscriptionFailure.engineFailed,
      );
      engine.chunkErrorTimes = 1;
      // Call 2 is the read before the reload: it heats up right after it.
      thermal.onCurrent = (call) {
        if (call == 2) thermal.setSilently(ThermalLevel.serious);
      };
      await start('g1');
      await until('g1', (s) => s.phase == TranscriptionJobPhase.pausedHot);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(engine.loads.length, 2);
      expect(engine.chunks.length, 1); // no inference while hot
      thermal.set(ThermalLevel.nominal);
      expect((await finished('g1')).phase, TranscriptionJobPhase.done);
    });
  });

  group('device log', () {
    test('no file path, model path or job id is logged, not even in a '
        'failure or its stack', () async {
      engine.segmentsFor = (call) {
        throw TranscriptionException(
          TranscriptionFailure.audioUnreadable,
          'cannot open /downloads/g1.mp3 and file:///Users/me/a b.mp3 '
          'with C:\\Users\\me\\m.bin',
        );
      };
      await start('g1');
      await finished('g1');
      final all = logs.join('\n');
      expect(all, contains('job failed'));
      expect(all, contains('<path>'));
      expect(all, isNot(contains('/downloads')));
      expect(all, isNot(contains('/models')));
      expect(all, isNot(contains('/Users')));
      expect(all, isNot(contains('C:\\')));
      expect(all, isNot(contains('feed.example.com')));
      expect(all, isNot(contains('g1')));
      expect(RegExp(r'(^|[\s(=])/[\w.]').hasMatch(all), isFalse);
    });

    test('every line is prefixed and each chunk logs its index, range and '
        'timings', () async {
      await start('g1');
      await finished('g1');
      expect(logs, everyElement(startsWith('BHC-transcription: ')));
      expect(
        logs,
        containsAllInOrder([
          contains('job start'),
          allOf(
            contains('chunk 1/4'),
            contains('0..300000'),
            contains('start'),
          ),
          allOf(contains('chunk 1/4'), contains('done'), contains('ms')),
          allOf(contains('chunk 4/4'), contains('900000..1200000')),
          contains('job done'),
        ]),
      );
    });

    test('a failure logs the full exception, kind and chunk range', () async {
      engine.segmentsFor = (call) {
        if (call.startMs == _chunk) {
          engine.chunkError = const TranscriptionException(
            TranscriptionFailure.busy,
            'the engine is already transcribing',
          );
        }
        return [];
      };
      await start('g1');
      await finished('g1');
      final line = logs.singleWhere((l) => l.contains('job failed'));
      expect(line, contains('chunk 3/4'));
      expect(line, contains('600000..900000'));
      expect(
        line,
        contains(
          'TranscriptionException(busy): the engine is already transcribing',
        ),
      );
    });

    test('a non-engine error logs its type and stack', () async {
      engine.loadError = null;
      engine.segmentsFor = (call) {
        if (call.startMs == 0) throw StateError('weird');
        return [];
      };
      await start('g1');
      await finished('g1');
      final line = logs.singleWhere((l) => l.contains('job failed'));
      expect(line, contains('StateError'));
      expect(line, contains('weird'));
      expect(line, contains('chunk 1/4'));
    });
  });

  group('failures', () {
    test(
      'an engine error half way: failed, nothing saved, model freed',
      () async {
        engine.segmentsFor = (call) {
          if (call.startMs == _chunk) {
            engine.chunkError = const TranscriptionException(
              TranscriptionFailure.engineFailed,
              'boom',
            );
          }
          return [
            TranscriptSegment(
              start: Duration(milliseconds: call.startMs),
              end: Duration(milliseconds: call.endMs),
              text: 't',
            ),
          ];
        };
        await start('g1');
        final state = await finished('g1');
        expect(state.phase, TranscriptionJobPhase.failed);
        expect(state.failure, TranscriptionJobFailure.engineFailed);
        expect(state.detail, contains('boom'));
        // The third chunk failed, was retried once after a reload and failed
        // again.
        expect(engine.chunks.length, 4);
        expect(engine.loads.length, 2);
        expect(transcripts.generatedSaves, 0);
        expect(engine.liveHandles, 0);
        expect(jobs.active, isNull);
      },
    );

    final byEngineFailure = {
      TranscriptionFailure.modelInvalid: TranscriptionJobFailure.modelInvalid,
      TranscriptionFailure.audioUnreadable:
          TranscriptionJobFailure.audioUnreadable,
      TranscriptionFailure.audioUnsupported:
          TranscriptionJobFailure.audioUnsupported,
      TranscriptionFailure.unsupportedDevice:
          TranscriptionJobFailure.unsupportedDevice,
      TranscriptionFailure.invalidRequest: TranscriptionJobFailure.engineFailed,
      TranscriptionFailure.engineFailed: TranscriptionJobFailure.engineFailed,
      TranscriptionFailure.busy: TranscriptionJobFailure.engineFailed,
      TranscriptionFailure.invalidHandle: TranscriptionJobFailure.engineFailed,
    };
    for (final MapEntry(key: failure, value: reason)
        in byEngineFailure.entries) {
      test('a chunk failing with ${failure.name} is ${reason.name}', () async {
        engine.chunkError = TranscriptionException(failure);
        await start('g1');
        final state = await finished('g1');
        expect(state.failure, reason);
        expect(transcripts.generatedSaves, 0);
      });
    }

    test('a model that does not load is modelInvalid', () async {
      engine.loadError = const TranscriptionException(
        TranscriptionFailure.modelInvalid,
      );
      await start('g1');
      final state = await finished('g1');
      expect(state.failure, TranscriptionJobFailure.modelInvalid);
      expect(engine.chunks, isEmpty);
      expect(transcripts.generatedSaves, 0);
    });

    test('an audio file with no duration is audioUnreadable', () async {
      engine.durationMs = 0;
      await start('g1');
      expect(
        (await finished('g1')).failure,
        TranscriptionJobFailure.audioUnreadable,
      );
      expect(engine.liveHandles, 0);
    });

    test('no speech anywhere: failed noText, nothing saved', () async {
      engine.segmentsFor = (_) => const [];
      await start('g1');
      expect((await finished('g1')).failure, TranscriptionJobFailure.noText);
      expect(transcripts.generatedSaves, 0);
    });

    test('a save that fails is failed saveFailed, not done', () async {
      transcripts.saveGeneratedResult = false;
      await start('g1');
      expect(
        (await finished('g1')).failure,
        TranscriptionJobFailure.saveFailed,
      );
      expect(transcripts.generated, isEmpty);
    });

    test(
      'a failed job can be started again after dismissing or directly',
      () async {
        engine.chunkError = const TranscriptionException(
          TranscriptionFailure.engineFailed,
        );
        await start('g1');
        await finished('g1');
        jobs.dismiss(_feed, 'g1');
        expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
        engine.chunkError = null;
        expect(await start('g1'), TranscriptionStart.started);
        expect((await finished('g1')).phase, TranscriptionJobPhase.done);
      },
    );

    test('dismiss never touches a running job', () async {
      engine.gate = Completer<void>();
      await start('g1');
      await chunksStarted(1);
      jobs.dismiss(_feed, 'g1');
      expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.running);
      engine.gate!.complete();
      await finished('g1');
    });
  });

  group('refusals', () {
    test('one episode at a time: a second one is refused, not queued, and '
        'the first is untouched', () async {
      engine.gate = Completer<void>();
      expect(await start('g1'), TranscriptionStart.started);
      await chunksStarted(1);
      expect(await start('g2'), TranscriptionStart.busy);
      expect(jobs.stateOf(_feed, 'g2'), const TranscriptionJobState.idle());
      expect(jobs.active, (feedUrl: _feed, guid: 'g1'));
      engine.gate!.complete();
      await finished('g1');
      // Not queued: g2 never ran by itself.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(jobs.stateOf(_feed, 'g2'), const TranscriptionJobState.idle());
      expect(transcripts.generated.keys, ['g1']);
      // The slot is free again.
      expect(await start('g2'), TranscriptionStart.started);
      await finished('g2');
      expect(transcripts.generated.keys, ['g1', 'g2']);
    });

    test('the same episode twice is alreadyRunning', () async {
      engine.gate = Completer<void>();
      await start('g1');
      expect(await start('g1'), TranscriptionStart.alreadyRunning);
      engine.gate!.complete();
      await finished('g1');
      expect(engine.loads.length, 1);
    });

    test('two starts in the same turn: one runs, one is refused', () async {
      final results = await Future.wait([start('g1'), start('g2')]);
      expect(results, [TranscriptionStart.started, TranscriptionStart.busy]);
      await finished('g1');
    });

    test(
      'an episode that is not downloaded is refused with nothing run',
      () async {
        files = FakeLocalEpisodeFiles();
        jobs = EngineTranscriptionJobs(
          engine: engine,
          models: models,
          files: files,
          transcripts: transcripts,
          thermal: thermal,
          foreground: foreground,
        );
        expect(await start('g1'), TranscriptionStart.notDownloaded);
        expect(engine.loads, isEmpty);
        expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.idle());
        expect(jobs.active, isNull);
      },
    );

    test('a model that is not ready is refused with nothing run', () async {
      models.paths.remove(TranscriptionModelId.best);
      expect(
        await start('g1', model: TranscriptionModelId.best),
        TranscriptionStart.modelNotReady,
      );
      expect(engine.loads, isEmpty);
      expect(jobs.active, isNull);
      // The other model still works.
      expect(await start('g1'), TranscriptionStart.started);
      await finished('g1');
    });

    test('a language whisper does not know is refused', () async {
      expect(
        await start('g1', language: 'xx'),
        TranscriptionStart.unsupportedLanguage,
      );
      expect(
        await start('g1', language: ''),
        TranscriptionStart.unsupportedLanguage,
      );
      expect(engine.loads, isEmpty);
    });

    test('a refusal leaves a failed or finished job of another episode as '
        'it is', () async {
      await start('g1');
      await finished('g1');
      expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.done());
      expect(await start('g3'), TranscriptionStart.notDownloaded);
      expect(jobs.stateOf(_feed, 'g1'), const TranscriptionJobState.done());
    });
  });

  test(
    'a normalized and an unnormalized feed URL are the same episode',
    () async {
      engine.gate = Completer<void>();
      await jobs.start(
        Uri.parse('https://FEED.example.com/rss'),
        _episode('g1'),
        modelId: TranscriptionModelId.standard,
        language: 'es',
      );
      expect(await start('g1'), TranscriptionStart.alreadyRunning);
      engine.gate!.complete();
      await finished('g1');
    },
  );

  test('watch answers the current state on listen', () async {
    expect(await states('g1').first, const TranscriptionJobState.idle());
    await start('g1');
    await finished('g1');
    expect(await states('g1').first, const TranscriptionJobState.done());
  });

  test('dispose cancels a running job and saves nothing', () async {
    engine.gate = Completer<void>();
    await start('g1');
    await chunksStarted(1);
    await jobs.dispose();
    expect(engine.liveHandles, 0);
    expect(transcripts.generatedSaves, 0);
  });
}
