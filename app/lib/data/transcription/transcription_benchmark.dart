import 'dart:async';
import 'dart:math' as math;

import '../../domain/download.dart';
import '../../domain/download_manager.dart' show LocalEpisodeFiles;
import '../../domain/transcription_engine.dart';
import '../../domain/transcription_jobs.dart';
import '../../domain/transcription_model.dart';
import '../../domain/transcription_speed.dart';
import 'device_log.dart';

/// The short speed check after a model download (android-transcription T3 a,
/// S4): when a model goes from not ready to ready, it transcribes 30 seconds
/// of an episode that is already downloaded and records the time it took as
/// the model's real-time factor.
///
/// There is no bundled sample, so it uses the user's own audio: the middle 30
/// s of the first usable downloaded episode (speech, not the intro music),
/// timed from the call to the engine, as a real chunk is; an episode under
/// 10 s or unreadable is passed over for the next one (three candidates at
/// most). It is skipped, never retried, when no episode is downloaded (the
/// first real chunk measures instead) or none of the candidates is usable,
/// when a job runs, when the phone is not at nominal (a throttled reading
/// would lie), or when the model already has a factor. A manual job that
/// starts while the benchmark holds the engine preempts it ([preempt]): the
/// chunk is cancelled, nothing is recorded, and the job waits only for the
/// handle to be disposed. The factor is written after the engine is released,
/// with a monotonic clock, and a sample that is not plausible is dropped. It only reacts to a download that finishes while the app
/// runs (downloading or verifying, then ready); a model found on the disk at
/// start is left alone.
class TranscriptionBenchmark {
  TranscriptionBenchmark({
    required this._engine,
    required this._models,
    required this._files,
    required this._downloads,
    required this._speed,
    required this._thermal,
    required this._jobActive,
    required this._language,
    ElapsedClock? elapsed,
    void Function(String line)? log,
  }) : _elapsed = elapsed ?? stopwatchClock(),
       _log = log ?? deviceLog;

  /// The slice that is timed.
  static const sampleMs = 30 * 1000;

  /// Less audio than this says nothing about the speed.
  static const minimumMs = 10 * 1000;

  /// How many downloaded episodes are tried for a usable one.
  static const maxCandidates = 3;

  final TranscriptionEngine _engine;
  final ModelManager _models;
  final LocalEpisodeFiles _files;
  final Future<List<EpisodeDownload>> Function() _downloads;
  final TranscriptionSpeedStore _speed;
  final ThermalMonitor _thermal;
  final bool Function() _jobActive;
  final String Function() _language;
  final ElapsedClock _elapsed;
  final void Function(String line) _log;

  StreamSubscription<Map<TranscriptionModelId, ModelStatus>>? _sub;
  var _phases = const <TranscriptionModelId, ModelPhase>{};
  var _idle = Future<void>.value();
  var _disposed = false;

  /// Completes when every benchmark asked for so far has ended.
  Future<void> get idle => _idle;

  Future<void>? _engineInUse;

  /// Non-null from just before engine load through handle disposal.
  Future<void>? get engineInUse => _engineInUse;

  var _preempted = false;

  /// A manual job wants the engine: cancels the benchmark's chunk when one is
  /// running (nothing is recorded then) and returns what completes when the
  /// handle is disposed; null when the benchmark does not hold the engine.
  Future<void>? preempt() {
    final inUse = _engineInUse;
    if (inUse == null) return null;
    _preempted = true;
    final handle = _handle;
    if (handle != null) {
      try {
        _engine.cancel(handle);
      } catch (_) {
        // The chunk ends by itself.
      }
    }
    return inUse;
  }

  TranscriptionHandle? _handle;

  void _say(String message) => _log('BHC-transcription: benchmark $message');

  /// Starts watching the models.
  void start() {
    _sub ??= _models.watch().listen((statuses) {
      final before = _phases;
      _phases = {for (final e in statuses.entries) e.key: e.value.phase};
      for (final e in _phases.entries) {
        final was = before[e.key];
        if (e.value == ModelPhase.ready &&
            (was == ModelPhase.downloading || was == ModelPhase.verifying)) {
          _idle = _idle.then((_) => _run(e.key));
        }
      }
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    // Not awaited: cancelling a generator-based stream waits for its next
    // event.
    unawaited(_sub?.cancel());
    _sub = null;
    await _idle;
  }

  Future<void> _run(TranscriptionModelId id) async {
    if (_disposed) return;
    final int took;
    final int length;
    try {
      final measured = await _measure(id);
      if (measured == null) return;
      (took, length) = measured;
    } catch (e) {
      return _say('failed: ${e.runtimeType}');
    }
    // The engine is released: the write does not hold a job back.
    try {
      final sample = took / length;
      if (!isPlausibleSpeedSample(sample)) {
        return _say('ignored an implausible sample: $took ms for $length ms');
      }
      final factor = await _speed.record(id, sample);
      _say('model=${id.name} took $took ms for $length ms: factor $factor');
    } catch (e) {
      _say('failed: ${e.runtimeType}');
    }
  }

  /// Times the sample while holding the engine; (ms it took, audio ms), or
  /// null when nothing is to be recorded. The engine is released on return.
  Future<(int, int)?> _measure(TranscriptionModelId id) async {
    TranscriptionHandle? handle;
    Completer<void>? release;
    try {
      if (await _speed.factorOf(id) != null) return null;
      if (_jobActive()) return _skip('a job is running');
      final level = await _thermal.current();
      if (level != ThermalLevel.nominal && level != ThermalLevel.unknown) {
        return _skip('the phone is ${level.name}');
      }
      final path = _models.pathOf(id);
      if (path == null) return null;
      final candidates = await _downloadedAudios();
      if (candidates.isEmpty) return _skip('no downloaded episode');
      (String, int)? sample;
      for (final audio in candidates) {
        try {
          final duration = await _engine.audioDurationMs(audio);
          if (duration >= minimumMs) {
            sample = (audio, duration);
            break;
          }
        } catch (_) {
          // Unreadable: the next one.
        }
      }
      if (sample == null) return _skip('no downloaded episode is usable');
      if (_disposed) return null;
      if (_jobActive()) return _skip('a job is running');
      // Publish the engine reservation in the same turn as the job check.
      release = Completer<void>();
      _engineInUse = release.future;
      _preempted = false;
      handle = await _engine.load(path);
      _handle = handle;
      if (_preempted) return _skip('a job wants the engine');
      final (audio, duration) = sample;
      final length = math.min(duration, sampleMs);
      final start = (duration - length) ~/ 2;
      final began = _elapsed();
      try {
        await _engine.transcribeChunk(
          handle,
          audioPath: audio,
          startMs: start,
          endMs: start + length,
          language: _language(),
        );
      } catch (_) {
        if (_preempted) return _skip('a job wants the engine');
        rethrow;
      }
      final took = (_elapsed() - began).inMilliseconds;
      return took <= 0 ? null : (took, length);
    } finally {
      _handle = null;
      if (handle != null) {
        try {
          await _engine.dispose(handle);
        } catch (_) {
          // Nothing to do about it.
        }
      }
      if (release != null) {
        _engineInUse = null;
        release.complete();
      }
    }
  }

  Null _skip(String why) {
    _say('skipped: $why');
    return null;
  }

  /// Up to [maxCandidates] downloaded episodes that have a local file.
  Future<List<String>> _downloadedAudios() async {
    final found = <String>[];
    for (final d in await _downloads()) {
      if (found.length >= maxCandidates) break;
      if (d.status != DownloadStatus.downloaded) continue;
      final path = await _files.localPath(d.feedUrl, d.guid);
      if (path != null) found.add(path);
    }
    return found;
  }
}
