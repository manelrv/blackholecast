import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../domain/download_manager.dart' show LocalEpisodeFiles;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../../domain/transcription_engine.dart';
import '../../domain/transcription_jobs.dart';
import '../../domain/transcription_model.dart';

/// [TranscriptionJobs] over a [TranscriptionEngine] (D34, T4 of
/// `odd/tasks/on-device-transcription.md`).
///
/// One job at a time, app-wide: a request for another episode while one runs
/// is refused ([TranscriptionStart.busy]), never queued. A job loads the model
/// once, then transcribes the downloaded file chunk by chunk
/// ([planTranscriptionChunks]); before each chunk it reads the thermal level
/// and, when it is hot (S9), waits for a cooler one (a pause loses nothing: the
/// segments of the finished chunks are kept in memory and the next chunk is the
/// one that waited). A cancel (S7) stops the running chunk through the engine
/// and discards everything; a failure keeps nothing either. Only when every
/// chunk is done is the transcript handed to [EpisodeTranscripts.saveGenerated]
/// (beside the download, indexed), so a partial transcript never exists.
///
/// It keeps no wakelock and does not react to the app lifecycle: the job runs
/// while the process is alive (the design asks the user to keep the app open)
/// and the engine is never told to stop because the app went to the background.
/// If the OS suspends or kills the process the job is simply gone (nothing was
/// saved) and the next start begins again.
class EngineTranscriptionJobs implements TranscriptionJobs {
  EngineTranscriptionJobs({
    required this._engine,
    required this._models,
    required this._files,
    required this._transcripts,
    required this._thermal,
    DateTime Function()? now,
    void Function(String line)? log,
  }) : _now = now ?? DateTime.now,
       _log = log ?? _debugLog;

  final TranscriptionEngine _engine;
  final ModelManager _models;
  final LocalEpisodeFiles _files;
  final EpisodeTranscripts _transcripts;
  final ThermalMonitor _thermal;
  final DateTime Function() _now;
  final void Function(String line) _log;

  /// Kept in release builds: `debugPrint` reaches the device log there, which
  /// is how a failure on a phone is diagnosed (the UI shows no detail).
  static void _debugLog(String line) => debugPrint(line);

  void _say(String message) => _log('BHC-transcription: $message');

  final _states = <String, TranscriptionJobState>{};
  final _changes =
      StreamController<(String, TranscriptionJobState)>.broadcast();
  _Job? _job;
  var _disposed = false;

  /// Normalized feed URL and GUID: the identity of an episode, like downloads.
  static String _idOf(Uri feedUrl, String guid) =>
      '${normalizeFeedUrl(feedUrl)}\u0000$guid';

  @override
  TranscriptionJobState stateOf(Uri feedUrl, String guid) =>
      _states[_idOf(feedUrl, guid)] ?? const TranscriptionJobState.idle();

  @override
  Stream<TranscriptionJobState> watch(Uri feedUrl, String guid) {
    final id = _idOf(feedUrl, guid);
    return Stream.multi((controller) {
      controller.add(_states[id] ?? const TranscriptionJobState.idle());
      final sub = _changes.stream.listen((event) {
        if (event.$1 == id) controller.add(event.$2);
      });
      controller.onCancel = sub.cancel;
    });
  }

  @override
  ({Uri feedUrl, String guid})? get active {
    final job = _job;
    return job == null ? null : (feedUrl: job.feedUrl, guid: job.guid);
  }

  void _emit(String id, TranscriptionJobState state) {
    _states[id] = state;
    if (!_changes.isClosed) _changes.add((id, state));
  }

  @override
  Future<TranscriptionStart> start(
    Uri feedUrl,
    Episode episode, {
    required TranscriptionModelId modelId,
    required String language,
  }) async {
    final id = _idOf(feedUrl, episode.guid);
    final running = _job;
    if (_disposed || running != null) {
      return running != null && running.id == id
          ? TranscriptionStart.alreadyRunning
          : TranscriptionStart.busy;
    }
    final code = whisperLanguageCode(language);
    if (code == null) return TranscriptionStart.unsupportedLanguage;
    final modelPath = _models.pathOf(modelId);
    if (modelPath == null) return TranscriptionStart.modelNotReady;
    // Claim the slot before the first await: two requests in the same turn
    // cannot both pass.
    final job = _Job(id, normalizeFeedUrl(feedUrl), episode, code);
    _job = job;
    final String? audioPath;
    try {
      audioPath = await _files.localPath(feedUrl, episode.guid);
    } catch (_) {
      _job = null;
      return TranscriptionStart.notDownloaded;
    }
    if (audioPath == null) {
      _job = null;
      return TranscriptionStart.notDownloaded;
    }
    if (_disposed) {
      _job = null;
      return TranscriptionStart.busy;
    }
    // Preparing (loading the model, measuring the audio): running with no
    // chunk yet.
    _emit(
      id,
      const TranscriptionJobState.running(progress: 0, chunk: 0, chunkCount: 0),
    );
    job.finished = _run(job, modelPath, audioPath);
    return TranscriptionStart.started;
  }

  @override
  Future<void> cancel(Uri feedUrl, String guid) async {
    final job = _job;
    if (job == null || job.id != _idOf(feedUrl, guid)) return;
    // Past the point of no return (the save has begun): let it finish.
    if (!job.saving) {
      job.cancelled = true;
      final handle = job.handle;
      if (handle != null) _engine.cancel(handle);
      job.wake?.complete();
    }
    await job.finished;
  }

  @override
  void dismiss(Uri feedUrl, String guid) {
    final id = _idOf(feedUrl, guid);
    final phase = _states[id]?.phase;
    if (phase == TranscriptionJobPhase.failed ||
        phase == TranscriptionJobPhase.done) {
      _emit(id, const TranscriptionJobState.idle());
    }
  }

  /// Cancels the running job (nothing is saved) and closes the streams.
  Future<void> dispose() async {
    _disposed = true;
    final job = _job;
    if (job != null) await cancel(job.feedUrl, job.guid);
    await _changes.close();
  }

  Future<void> _run(_Job job, String modelPath, String audioPath) async {
    TranscriptionJobState outcome;
    String? error;
    StackTrace? stack;
    _say(
      'job start id=${job.id.replaceAll('\u0000', ' ')} model=$modelPath '
      'audio=$audioPath language=${job.language}',
    );
    try {
      outcome = await _work(job, modelPath, audioPath);
    } on TranscriptionException catch (e, st) {
      error = '$e';
      stack = st;
      outcome = job.cancelled || e.isCancelled
          ? const TranscriptionJobState.idle()
          : TranscriptionJobState.failed(_reasonOf(e.failure), e.toString());
    } catch (e, st) {
      error = '${e.runtimeType}: $e';
      stack = st;
      outcome = job.cancelled
          ? const TranscriptionJobState.idle()
          : TranscriptionJobState.failed(
              TranscriptionJobFailure.engineFailed,
              e.toString(),
            );
    }
    _logOutcome(job, outcome, error, stack);
    final handle = job.handle;
    if (handle != null) {
      try {
        await _engine.dispose(handle);
      } catch (_) {
        // The job's outcome stands.
      }
    }
    _job = null;
    _emit(job.id, outcome);
  }

  void _logOutcome(
    _Job job,
    TranscriptionJobState outcome,
    String? error,
    StackTrace? stack,
  ) {
    final where = job.chunkRange == null
        ? 'before the first chunk'
        : 'chunk ${job.chunkLabel} ${job.chunkRange}, '
              '${_now().difference(job.chunkStartedAt!).inMilliseconds} ms '
              'into it';
    switch (outcome.phase) {
      case TranscriptionJobPhase.failed:
        _say(
          'job failed (${outcome.failure}) at $where: '
          '${error ?? outcome.detail}'
          '${stack == null ? '' : '\n$stack'}',
        );
      case TranscriptionJobPhase.done:
        _say('job done');
      default:
        _say('job cancelled at $where');
    }
  }

  Future<TranscriptionJobState> _work(
    _Job job,
    String modelPath,
    String audioPath,
  ) async {
    final handle = await _engine.load(modelPath);
    job.handle = handle;
    if (job.cancelled) return const TranscriptionJobState.idle();
    final durationMs = await _engine.audioDurationMs(audioPath);
    final chunks = planTranscriptionChunks(durationMs);
    if (chunks.isEmpty) {
      return const TranscriptionJobState.failed(
        TranscriptionJobFailure.audioUnreadable,
        'the audio has no duration',
      );
    }
    final segments = <TranscriptSegment>[];
    var doneMs = 0;
    for (var i = 0; i < chunks.length; i++) {
      final (startMs, endMs) = chunks[i];
      TranscriptionJobState at(double fraction, {bool paused = false}) {
        final processed = doneMs + fraction * (endMs - startMs);
        final active = job.activeTime(_now());
        Duration? remaining;
        if (processed > 0 && active.inMilliseconds > 0) {
          final speed = processed / active.inMilliseconds;
          remaining = Duration(
            milliseconds: ((durationMs - processed) / speed).round(),
          );
        }
        final progress = (processed / durationMs).clamp(0.0, 1.0);
        return paused
            ? TranscriptionJobState.pausedHot(
                progress: progress,
                chunk: i + 1,
                chunkCount: chunks.length,
                remaining: remaining,
              )
            : TranscriptionJobState.running(
                progress: progress,
                chunk: i + 1,
                chunkCount: chunks.length,
                remaining: remaining,
              );
      }

      await _waitUntilCool(job, () => at(0, paused: true));
      if (job.cancelled) return const TranscriptionJobState.idle();
      job.resumedAt ??= _now();
      job
        ..chunkLabel = '${i + 1}/${chunks.length}'
        ..chunkRange = '$startMs..$endMs'
        ..chunkStartedAt = _now();
      _say('chunk ${job.chunkLabel} ${job.chunkRange} start');
      _emit(job.id, at(0));
      final result = await _engine.transcribeChunk(
        handle,
        audioPath: audioPath,
        startMs: startMs,
        endMs: endMs,
        language: job.language,
        onProgress: (p) {
          if (!job.cancelled) _emit(job.id, at(p.clamp(0.0, 1.0)));
        },
      );
      _say(
        'chunk ${job.chunkLabel} ${job.chunkRange} done in '
        '${_now().difference(job.chunkStartedAt!).inMilliseconds} ms, '
        '${result.length} segments',
      );
      if (job.cancelled) return const TranscriptionJobState.idle();
      segments.addAll(result);
      doneMs = endMs;
    }
    if (segments.every((s) => s.text.trim().isEmpty)) {
      return const TranscriptionJobState.failed(
        TranscriptionJobFailure.noText,
        'no speech found',
      );
    }
    job.saving = true;
    final saved = await _transcripts.saveGenerated(
      job.feedUrl,
      job.episode,
      segments,
    );
    return saved
        ? const TranscriptionJobState.done()
        : const TranscriptionJobState.failed(
            TranscriptionJobFailure.saveFailed,
            'the transcript could not be saved with the download',
          );
  }

  /// S9: returns when the device is not hot (at once when it is not), showing
  /// [paused] while it waits; also returns when the job is cancelled. The wait
  /// ends on the monitor's next reading, which is checked again (a reading
  /// that is still hot keeps the job paused).
  Future<void> _waitUntilCool(
    _Job job,
    TranscriptionJobState Function() paused,
  ) async {
    if (!(await _thermal.current()).isHot || job.cancelled) return;
    // Working time stops counting while paused.
    final since = job.resumedAt;
    if (since != null) {
      job.activeBefore += _now().difference(since);
      job.resumedAt = null;
    }
    _emit(job.id, paused());
    var poked = false;
    final sub = _thermal.watch().listen((_) {
      poked = true;
      job.wake?.complete();
    });
    try {
      while (!job.cancelled) {
        if (!(await _thermal.current()).isHot) break;
        if (job.cancelled) break;
        if (!poked) {
          final waiter = Completer<void>();
          job.wake = waiter;
          await waiter.future;
          job.wake = null;
        }
        poked = false;
      }
    } finally {
      job.wake = null;
      await sub.cancel();
    }
  }

  static TranscriptionJobFailure _reasonOf(
    TranscriptionFailure failure,
  ) => switch (failure) {
    TranscriptionFailure.modelInvalid => TranscriptionJobFailure.modelInvalid,
    TranscriptionFailure.audioUnreadable =>
      TranscriptionJobFailure.audioUnreadable,
    TranscriptionFailure.audioUnsupported =>
      TranscriptionJobFailure.audioUnsupported,
    TranscriptionFailure.unsupportedDevice =>
      TranscriptionJobFailure.unsupportedDevice,
    TranscriptionFailure.cancelled ||
    TranscriptionFailure.invalidRequest ||
    TranscriptionFailure.engineFailed ||
    TranscriptionFailure.busy ||
    TranscriptionFailure.invalidHandle => TranscriptionJobFailure.engineFailed,
  };
}

class _Job {
  _Job(this.id, this.feedUrl, this.episode, this.language);

  final String id;
  final Uri feedUrl;
  final Episode episode;
  final String language;

  String get guid => episode.guid;

  TranscriptionHandle? handle;

  /// The chunk being worked on, for the device log.
  String? chunkLabel;
  String? chunkRange;
  DateTime? chunkStartedAt;
  var cancelled = false;
  var saving = false;

  /// Completes the pause wait early (a thermal reading arrived or the job was
  /// cancelled).
  Completer<void>? wake;

  Future<void> finished = Future.value();

  /// Working time before the current stretch, and when the current stretch
  /// began (null: not working: before the first chunk or paused).
  Duration activeBefore = Duration.zero;
  DateTime? resumedAt;

  Duration activeTime(DateTime now) {
    final since = resumedAt;
    return since == null ? activeBefore : activeBefore + now.difference(since);
  }
}
