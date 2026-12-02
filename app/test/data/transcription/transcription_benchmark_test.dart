import 'dart:async';

import 'package:blackholecast/data/transcription/engine_transcription_jobs.dart';
import 'package:blackholecast/data/transcription/transcription_benchmark.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcription_engine.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_transcripts.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_model_manager.dart';
import '../../support/fake_thermal_monitor.dart';
import '../../support/fake_transcription_engine.dart';
import '../../support/fake_transcription_foreground.dart';
import '../../support/fake_transcription_speed_store.dart';

/// android-transcription T3 (a): the benchmark after a model download: the
/// middle 30 s of a downloaded episode, timed.
final _feed = Uri.parse('https://feed.example.com/rss');

EpisodeDownload _downloaded(String guid) => EpisodeDownload(
  feedUrl: _feed,
  guid: guid,
  status: DownloadStatus.downloaded,
  bytes: 1,
  totalBytes: 1,
  createdAt: DateTime(2026),
);

void main() {
  late FakeTranscriptionEngine engine;
  late FakeModelManager models;
  late FakeLocalEpisodeFiles files;
  late FakeThermalMonitor thermal;
  late FakeTranscriptionSpeedStore speed;
  late DateTime clock;
  late bool jobActive;
  late EngineTranscriptionJobs jobs;
  late Future<List<EpisodeDownload>> Function() readDownloads;
  late List<EpisodeDownload> downloaded;
  late List<String> logs;
  late TranscriptionBenchmark benchmark;

  setUp(() {
    engine = FakeTranscriptionEngine()..durationMs = 60 * 60 * 1000;
    models = FakeModelManager()
      ..paths[TranscriptionModelId.standard] = '/models/small.bin';
    files = FakeLocalEpisodeFiles({(_feed, 'g1'): '/downloads/g1.mp3'});
    thermal = FakeThermalMonitor();
    speed = FakeTranscriptionSpeedStore();
    clock = DateTime.utc(2026, 12, 2, 10);
    jobActive = false;
    downloaded = [_downloaded('g1')];
    readDownloads = () async => downloaded;
    logs = [];
    jobs = EngineTranscriptionJobs(
      engine: engine,
      models: models,
      files: files,
      transcripts: FakeEpisodeTranscripts(),
      thermal: thermal,
      foreground: FakeTranscriptionForeground(),
      benchmarkInProgress: () => benchmark.engineInUse,
      log: logs.add,
    );
    // A chunk takes 45 s of wall time: factor 1.5 over 30 s of audio.
    engine.segmentsFor = (call) {
      clock = clock.add(const Duration(seconds: 45));
      return const [];
    };
    benchmark = TranscriptionBenchmark(
      engine: engine,
      models: models,
      files: files,
      downloads: () => readDownloads(),
      speed: speed,
      thermal: thermal,
      jobActive: () => jobActive || jobs.active != null,
      language: () => 'es',
      now: () => clock,
      log: logs.add,
    );
  });

  tearDown(() async {
    await jobs.dispose();
    await benchmark.dispose();
  });

  Future<TranscriptionStart> startJob() => jobs.start(
    _feed,
    Episode(
      guid: 'g1',
      title: 'Episode',
      enclosure: Enclosure(url: Uri.parse('https://feed.example.com/g1.mp3')),
    ),
    modelId: TranscriptionModelId.standard,
    language: 'es',
  );

  /// The model goes from verifying to ready (a download that just ended).
  Future<void> becomesReady() async {
    models.set(TranscriptionModelId.standard, const ModelStatus.verifying());
    await Future<void>.delayed(Duration.zero);
    models.set(TranscriptionModelId.standard, const ModelStatus.ready());
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await benchmark.idle;
  }

  Future<void> started() async {
    benchmark.start();
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }

  test('a model that becomes ready is timed on the middle 30 s of a '
      'downloaded episode and the factor is recorded', () async {
    await started();
    await becomesReady();
    expect(engine.chunks.length, 1);
    final call = engine.chunks.single;
    expect(call.audioPath, '/downloads/g1.mp3');
    expect(
      (call.startMs, call.endMs),
      (30 * 60 * 1000 - 15000, 30 * 60 * 1000 + 15000),
    );
    expect(call.language, 'es');
    expect(speed.records, [(TranscriptionModelId.standard, 1.5)]);
    expect(engine.liveHandles, 0, reason: 'the engine is disposed');
  });

  test('a model already ready when the app started is not benchmarked '
      '(only a download that just finished)', () async {
    models.set(TranscriptionModelId.standard, const ModelStatus.ready());
    await started();
    await benchmark.idle;
    expect(engine.chunks, isEmpty);
    expect(speed.records, isEmpty);
  });

  test('skipped when no episode is downloaded', () async {
    downloaded = [];
    await started();
    await becomesReady();
    expect(engine.loads, isEmpty);
    expect(speed.records, isEmpty);
  });

  test('skipped while a job runs', () async {
    jobActive = true;
    await started();
    await becomesReady();
    expect(engine.loads, isEmpty);
    expect(speed.records, isEmpty);
  });

  test('benchmark skips if a job claims the engine during setup', () async {
    final reading = Completer<void>();
    final audio = Completer<List<EpisodeDownload>>();
    final work = engine.gate = Completer<void>();
    readDownloads = () {
      reading.complete();
      return audio.future;
    };
    await started();
    final measurement = becomesReady();
    try {
      await reading.future;
      expect(await startJob(), TranscriptionStart.started);
      audio.complete(downloaded);
      await Future<void>.delayed(Duration.zero);
      expect(engine.loads, hasLength(1));
      expect(engine.liveHandles, 1);
    } finally {
      if (!audio.isCompleted) audio.complete(downloaded);
      work.complete();
      await measurement;
    }
  });

  for (final cancel in [false, true]) {
    test(
      cancel
          ? 'cancelled job does not load after benchmark'
          : 'job loads only after benchmark disposes its handle',
      () async {
        final work = engine.gate = Completer<void>();
        final reading = Completer<void>();
        readDownloads = () async {
          reading.complete();
          return downloaded;
        };
        await started();
        final measurement = becomesReady();
        Future<void>? cancellation;
        try {
          await reading.future;
          await Future<void>.delayed(Duration.zero);
          expect(engine.liveHandles, 1);
          expect(await startJob(), TranscriptionStart.started);
          if (cancel) cancellation = jobs.cancel(_feed, 'g1');
          expect(engine.loads, hasLength(1));
          expect(engine.liveHandles, 1);
        } finally {
          work.complete();
          await measurement;
          await cancellation;
        }
        if (cancel) {
          expect(engine.loads, hasLength(1));
          expect(jobs.stateOf(_feed, 'g1').phase, TranscriptionJobPhase.idle);
        } else {
          expect(engine.loads, hasLength(2));
          expect(engine.disposed.first, engine.chunks.first.handle);
        }
      },
    );
  }

  test('skipped when the phone is not at nominal', () async {
    thermal.level = ThermalLevel.fair;
    await started();
    await becomesReady();
    expect(engine.loads, isEmpty);
    expect(speed.records, isEmpty);
  });

  test('skipped when the audio is shorter than 10 s', () async {
    engine.durationMs = 9000;
    await started();
    await becomesReady();
    expect(engine.chunks, isEmpty);
    expect(speed.records, isEmpty);
    expect(engine.liveHandles, 0);
  });

  test('skipped when a factor is already known', () async {
    speed.factors[TranscriptionModelId.standard] = 1.2;
    await started();
    await becomesReady();
    expect(engine.loads, isEmpty);
    expect(speed.records, isEmpty);
  });

  test('a short episode is timed over what it has, from its start', () async {
    engine.durationMs = 20000;
    await started();
    await becomesReady();
    expect(
      (engine.chunks.single.startMs, engine.chunks.single.endMs),
      (0, 20000),
    );
    expect(speed.records.single.$2, closeTo(45 / 20, 1e-9));
  });

  test('an engine failure is logged and nothing is recorded', () async {
    engine.chunkError = const TranscriptionException(
      TranscriptionFailure.engineFailed,
    );
    await started();
    await becomesReady();
    expect(speed.records, isEmpty);
    expect(engine.liveHandles, 0);
    expect(logs.join('\n'), contains('benchmark'));
  });
}
