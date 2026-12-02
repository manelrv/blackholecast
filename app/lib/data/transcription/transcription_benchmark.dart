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
/// s of the first downloaded episode (speech, not the intro music), timed from
/// the call to the engine, as a real chunk is. It is skipped, never
/// retried, when no episode is downloaded (the first real chunk measures
/// instead), when a job runs, when the phone is not at nominal (a throttled
/// reading would lie), when the audio is under 10 s, or when the model already
/// has a factor. It only reacts to a download that finishes while the app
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
    DateTime Function()? now,
    void Function(String line)? log,
  }) : _now = now ?? DateTime.now,
       _log = log ?? deviceLog;

  /// The slice that is timed.
  static const sampleMs = 30 * 1000;

  /// Less audio than this says nothing about the speed.
  static const minimumMs = 10 * 1000;

  final TranscriptionEngine _engine;
  final ModelManager _models;
  final LocalEpisodeFiles _files;
  final Future<List<EpisodeDownload>> Function() _downloads;
  final TranscriptionSpeedStore _speed;
  final ThermalMonitor _thermal;
  final bool Function() _jobActive;
  final String Function() _language;
  final DateTime Function() _now;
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
    TranscriptionHandle? handle;
    Completer<void>? release;
    try {
      if (await _speed.factorOf(id) != null) return;
      if (_jobActive()) return _say('skipped: a job is running');
      final level = await _thermal.current();
      if (level != ThermalLevel.nominal && level != ThermalLevel.unknown) {
        return _say('skipped: the phone is ${level.name}');
      }
      final path = _models.pathOf(id);
      if (path == null) return;
      final audio = await _firstDownloadedAudio();
      if (audio == null) return _say('skipped: no downloaded episode');
      if (_disposed) return;
      if (_jobActive()) return _say('skipped: a job is running');
      // Publish the engine reservation in the same turn as the job check.
      release = Completer<void>();
      _engineInUse = release.future;
      handle = await _engine.load(path);
      final duration = await _engine.audioDurationMs(audio);
      if (duration < minimumMs) return _say('skipped: the audio is too short');
      final length = math.min(duration, sampleMs);
      final start = (duration - length) ~/ 2;
      final began = _now();
      await _engine.transcribeChunk(
        handle,
        audioPath: audio,
        startMs: start,
        endMs: start + length,
        language: _language(),
      );
      final took = _now().difference(began).inMilliseconds;
      if (took <= 0) return;
      final factor = await _speed.record(id, took / length);
      _say('model=${id.name} took $took ms for $length ms: factor $factor');
    } catch (e) {
      _say('failed: ${e.runtimeType}');
    } finally {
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

  Future<String?> _firstDownloadedAudio() async {
    for (final d in await _downloads()) {
      if (d.status != DownloadStatus.downloaded) continue;
      final path = await _files.localPath(d.feedUrl, d.guid);
      if (path != null) return path;
    }
    return null;
  }
}
