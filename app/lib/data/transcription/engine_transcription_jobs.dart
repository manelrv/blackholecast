import 'dart:async';

import '../../domain/download_manager.dart' show LocalEpisodeFiles;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../../domain/transcription_engine.dart';
import '../../domain/transcription_jobs.dart';
import '../../domain/transcription_model.dart';
import '../../domain/transcription_speed.dart';
import 'device_log.dart';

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
/// Adaptive throttling ([thermalPaceFor]): at nominal a chunk runs at full
/// speed; at fair it runs with half the threads and, after it, the job idles
/// for as long as the chunk took (about a 50 % duty cycle) before the next
/// one, so the phone does not reach serious. The gap ends early on cancel or
/// when the app leaves the foreground, and its time counts in the estimate.
///
/// S3: it runs while the app is in the foreground ([TranscriptionForeground]). iOS
/// aborts GPU work submitted from the background and ggml-metal then stays in
/// an error state, so when the app leaves the foreground the running chunk is
/// cancelled at once (not a user cancel; finished chunks are kept) and the job
/// is `pausedBackground`. When the app returns the engine is disposed and
/// loaded again (it cannot recover in-process) and the interrupted chunk runs
/// again from its start. A chunk that fails with `engineFailed` while the app
/// is (or was during the chunk) in the background is the same pause (the abort
/// can land before the lifecycle event); in the foreground it is retried once
/// after a reload and fails the job if it fails again. There is no wakelock;
/// if the OS kills the process the job is simply gone (nothing was saved) and
/// the next start begins again.
class EngineTranscriptionJobs implements TranscriptionJobs {
  EngineTranscriptionJobs({
    required this._engine,
    required this._models,
    required this._files,
    required this._transcripts,
    required this._thermal,
    required this._foreground,
    this._speed,
    this._preemptBenchmark,
    ElapsedClock? elapsed,
    void Function(String line)? log,
    Timer Function(Duration delay, void Function() callback)? timer,
  }) : _elapsed = elapsed ?? stopwatchClock(),
       _timer = timer ?? Timer.new,
       _log = log ?? _debugLog;

  final TranscriptionEngine _engine;
  final ModelManager _models;
  final LocalEpisodeFiles _files;
  final EpisodeTranscripts _transcripts;
  final ThermalMonitor _thermal;
  final TranscriptionForeground _foreground;

  /// Where the measured speed is kept (null: not measured, estimate from this
  /// job only).
  final TranscriptionSpeedStore? _speed;

  /// Asks the speed check to give the engine up (cancelling its chunk);
  /// returns what completes when its handle is disposed, null when it holds
  /// none.
  final Future<void>? Function()? _preemptBenchmark;

  /// Monotonic: every duration this class measures (a chunk, the working
  /// time) comes from here, never from the wall clock.
  final ElapsedClock _elapsed;
  final Timer Function(Duration delay, void Function() callback) _timer;
  final void Function(String line) _log;

  /// Also reaches the device log in release builds (the UI shows no detail, so
  /// a failure on a phone is diagnosed from it).
  static void _debugLog(String line) => deviceLog(line);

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
    final job = _Job(
      id,
      normalizeFeedUrl(feedUrl),
      episode,
      code,
      modelId.name,
      modelId,
    );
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
      job.poke();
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
    // No ids or paths in the log (S5): only operational fields.
    _say('job start language=${job.language} model=${job.model}');
    final foregroundSub = _foreground.changes.listen((foreground) {
      _say('app ${foreground ? 'foreground' : 'background'}');
      if (!foreground) job.backgrounds++;
      if (!foreground && job.chunkActive && !job.cancelled) {
        // Stop the GPU work now; the chunk starts again on return.
        job.interrupted = true;
        final handle = job.handle;
        if (handle != null) _engine.cancel(handle);
      }
      job.poke();
    });
    try {
      outcome = await _work(job, modelPath, audioPath);
    } on TranscriptionException catch (e, st) {
      error = '$e';
      stack = st;
      // Only a user cancel is idle: a cancellation nobody asked for (a stale
      // native flag after an interruption) is a failure, never a silent drop.
      outcome = job.cancelled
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
    await foregroundSub.cancel();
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
              '${(_elapsed() - job.chunkStartedAt!).inMilliseconds} ms '
              'into it';
    switch (outcome.phase) {
      case TranscriptionJobPhase.failed:
        _say(
          'job failed (${outcome.failure}) at $where: '
          '${redactPaths(error ?? outcome.detail)}'
          '${stack == null ? '' : '\n${redactPaths(stack.toString())}'}',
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
    // The job already owns its slot, so no benchmark can start while this
    // job waits for one that already uses the engine: that one is asked to
    // stop and only its handle disposal is awaited.
    final pending = _preemptBenchmark?.call();
    if (pending != null) {
      await pending;
      if (job.cancelled) return const TranscriptionJobState.idle();
    }
    job.handle = await _engine.load(modelPath);
    if (job.cancelled) return const TranscriptionJobState.idle();
    final durationMs = await _engine.audioDurationMs(audioPath);
    final chunks = planTranscriptionChunks(durationMs);
    if (chunks.isEmpty) {
      return const TranscriptionJobState.failed(
        TranscriptionJobFailure.audioUnreadable,
        'the audio has no duration',
      );
    }
    try {
      job.factor = await _speed?.factorOf(job.modelId);
    } catch (_) {
      // Without it the estimate comes from this job's own pace.
    }
    final segments = <TranscriptSegment>[];
    var doneMs = 0;
    for (var i = 0; i < chunks.length; i++) {
      final (startMs, endMs) = chunks[i];
      TranscriptionJobState at(
        double fraction, {
        TranscriptionJobPhase phase = TranscriptionJobPhase.running,
      }) {
        final processed = doneMs + fraction * (endMs - startMs);
        final active = job.activeTime(_elapsed());
        Duration? remaining;
        final known = job.factor;
        if (known != null && !job.throttled) {
          // The measured speed of the model on this device, corrected by
          // this job's own full-speed pace once it has enough audio behind
          // it; a throttled pace (with its gaps) is only known from this
          // job's own clock.
          final current = job.chunkActive ? fraction * (endMs - startMs) : 0.0;
          final liveAudio =
              job.fullSpeedAudio + Duration(milliseconds: current.round());
          final liveWork = job.chunkActive
              ? job.fullSpeedWork + (_elapsed() - job.chunkStartedAt!)
              : job.fullSpeedWork;
          final factor = estimateFactor(
            stored: known,
            live: liveAudio > Duration.zero
                ? liveWork.inMicroseconds / liveAudio.inMicroseconds
                : null,
            liveAudio: liveAudio,
          );
          remaining = Duration(
            milliseconds: ((durationMs - processed) * factor).round(),
          );
        } else if (processed > 0 && active.inMilliseconds > 0) {
          final speed = processed / active.inMilliseconds;
          remaining = Duration(
            milliseconds: ((durationMs - processed) / speed).round(),
          );
        }
        final progress = (processed / durationMs).clamp(0.0, 1.0);
        return switch (phase) {
          TranscriptionJobPhase.pausedHot => TranscriptionJobState.pausedHot(
            progress: progress,
            chunk: i + 1,
            chunkCount: chunks.length,
            remaining: remaining,
          ),
          TranscriptionJobPhase.pausedBackground =>
            TranscriptionJobState.pausedBackground(
              progress: progress,
              chunk: i + 1,
              chunkCount: chunks.length,
              remaining: remaining,
            ),
          _ => TranscriptionJobState.running(
            progress: progress,
            chunk: i + 1,
            chunkCount: chunks.length,
            remaining: remaining,
            throttled: job.throttled,
          ),
        };
      }

      var retriedAfterFailure = false;
      // The retry was just decided and has not run yet.
      var retryPending = false;
      var level = ThermalLevel.unknown;
      var pace = ThermalPace.full;
      late List<TranscriptSegment> result;
      while (true) {
        // The app must be in the foreground and the device cool; either can
        // change while waiting for the other, so check both again.
        while (true) {
          // The app left while a failure retry waited to run: that failure
          // was the background abort, so the retry is not spent.
          void refundRetry() {
            if (!retryPending) return;
            retryPending = false;
            retriedAfterFailure = false;
            job.needsReload = true;
          }

          if (!_foreground.isForeground) refundRetry();
          await _waitForeground(
            job,
            () => at(0, phase: TranscriptionJobPhase.pausedBackground),
          );
          if (job.cancelled) return const TranscriptionJobState.idle();
          level = await _waitUntilCool(
            job,
            () => at(0, phase: TranscriptionJobPhase.pausedHot),
          );
          if (job.cancelled) return const TranscriptionJobState.idle();
          if (!_foreground.isForeground) {
            refundRetry();
            continue;
          }
          if (job.needsReload) {
            await _reload(job, modelPath);
            if (job.cancelled) return const TranscriptionJobState.idle();
            // The reload took time: the device may have heated up meanwhile.
            continue;
          }
          if (_foreground.isForeground) break;
          // Left again while the model loaded: nothing ran, wait once more.
        }
        job.resumedAt ??= _elapsed();
        pace = thermalPaceFor(level);
        job.throttled = pace.throttled;
        // Nominal: the engine's own thread count, untouched.
        final threads = pace.throttled
            ? pace.threadsFor(_engine.fullSpeedThreads)
            : null;
        job
          ..chunkLabel = '${i + 1}/${chunks.length}'
          ..chunkRange = '$startMs..$endMs'
          ..chunkStartedAt = _elapsed()
          ..interrupted = false
          ..chunkActive = true;
        retryPending = false;
        _say(
          'chunk ${job.chunkLabel} ${job.chunkRange} start '
          'level=${level.name} threads=${threads ?? 'default'}',
        );
        _emit(job.id, at(0));
        final epoch = job.backgrounds;
        try {
          final chunkResult = await _engine.transcribeChunk(
            job.handle!,
            audioPath: audioPath,
            startMs: startMs,
            endMs: endMs,
            language: job.language,
            threads: threads,
            onProgress: (p) {
              if (!job.cancelled && !job.interrupted) {
                _emit(job.id, at(p.clamp(0.0, 1.0)));
              }
            },
          );
          job.chunkActive = false;
          if (job.interrupted && !job.cancelled) {
            // The app left after the native work finished but before this
            // continuation: a cancel may be armed in the engine, so the
            // result is dropped and the chunk runs again on a fresh engine.
            _say(
              'chunk ${job.chunkLabel} finished but interrupted by the '
              'background',
            );
            job.needsReload = true;
            continue;
          }
          result = chunkResult;
          break;
        } on TranscriptionException catch (e) {
          job.chunkActive = false;
          if (job.cancelled) return const TranscriptionJobState.idle();
          final leftForeground =
              job.interrupted ||
              !_foreground.isForeground ||
              job.backgrounds != epoch;
          if (e.isCancelled && job.interrupted) {
            _say('chunk ${job.chunkLabel} interrupted by the background');
            job.needsReload = true;
            continue;
          }
          if (e.failure == TranscriptionFailure.engineFailed) {
            if (leftForeground) {
              _say('chunk ${job.chunkLabel} failed in the background: $e');
              job.needsReload = true;
              continue;
            }
            if (!retriedAfterFailure) {
              retriedAfterFailure = true;
              retryPending = true;
              _say('chunk ${job.chunkLabel} failed, retrying once: $e');
              job.needsReload = true;
              continue;
            }
          }
          rethrow;
        }
      }
      _say(
        'chunk ${job.chunkLabel} ${job.chunkRange} done in '
        '${(_elapsed() - job.chunkStartedAt!).inMilliseconds} ms, '
        '${result.length} segments',
      );
      if (job.cancelled) return const TranscriptionJobState.idle();
      if (!pace.throttled) {
        await _recordSpeed(job, endMs - startMs);
        if (job.cancelled) return const TranscriptionJobState.idle();
      }
      segments.addAll(result);
      doneMs = endMs;
      if (pace.gapFactor > 0 && i < chunks.length - 1) {
        final took = _elapsed() - job.chunkStartedAt!;
        final gap = Duration(
          microseconds: (took.inMicroseconds * pace.gapFactor).round(),
        );
        _say(
          'chunk ${job.chunkLabel} cool-down level=${level.name} '
          'gap=${gap.inMilliseconds} ms',
        );
        await _cooldown(job, gap);
        if (job.cancelled) return const TranscriptionJobState.idle();
      }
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
      language: job.language,
      model: job.model,
    );
    return saved
        ? const TranscriptionJobState.done()
        : const TranscriptionJobState.failed(
            TranscriptionJobFailure.saveFailed,
            'the transcript could not be saved',
          );
  }

  /// Keeps the real-time factor of the chunk that just finished (processing
  /// ms / audio ms) in the store; never fails the job.
  Future<void> _recordSpeed(_Job job, int audioMs) async {
    final store = _speed;
    final took = _elapsed() - job.chunkStartedAt!;
    if (audioMs <= 0 || took <= Duration.zero) return;
    // The pace of this job at full speed, for the estimate.
    job
      ..fullSpeedAudio += Duration(milliseconds: audioMs)
      ..fullSpeedWork += took;
    final sample = took.inMilliseconds / audioMs;
    if (store == null || !isPlausibleSpeedSample(sample)) return;
    try {
      job.factor = await store.record(job.modelId, sample);
    } catch (_) {
      // Only the estimate suffers.
    }
  }

  /// Stops the working-time clock (a pause does not count in the estimate).
  void _stopClock(_Job job) {
    final since = job.resumedAt;
    if (since != null) {
      job.activeBefore += _elapsed() - since;
      job.resumedAt = null;
    }
  }

  /// S3: returns when the app is in the foreground (at once when it is),
  /// showing [paused] while it waits; also returns when the job is cancelled.
  Future<void> _waitForeground(
    _Job job,
    TranscriptionJobState Function() paused,
  ) async {
    if (_foreground.isForeground || job.cancelled) return;
    _stopClock(job);
    _emit(job.id, paused());
    while (!job.cancelled && !_foreground.isForeground) {
      final waiter = Completer<void>();
      job.wake = waiter;
      await waiter.future;
      job.wake = null;
    }
  }

  /// Frees the engine and loads it again: after an abort in the background
  /// Metal cannot recover in this process.
  Future<void> _reload(_Job job, String modelPath) async {
    job.needsReload = false;
    final old = job.handle;
    job.handle = null;
    if (old != null) {
      try {
        await _engine.dispose(old);
      } catch (_) {
        // The new load decides.
      }
    }
    _say('reloading the engine');
    job.handle = await _engine.load(modelPath);
  }

  /// S9: returns when the device is not hot (at once when it is not), showing
  /// [paused] while it waits; also returns when the job is cancelled. The wait
  /// ends on the monitor's next reading, which is checked again (a reading
  /// that is still hot keeps the job paused).
  Future<ThermalLevel> _waitUntilCool(
    _Job job,
    TranscriptionJobState Function() paused,
  ) async {
    var level = await _thermal.current();
    if (!level.isHot || job.cancelled) return level;
    if (!_foreground.isForeground) return level;
    // Working time stops counting while paused.
    _stopClock(job);
    _emit(job.id, paused());
    var poked = false;
    final sub = _thermal.watch().listen((_) {
      poked = true;
      job.poke();
    });
    try {
      // Leaving the foreground ends this wait too: the caller waits for the
      // app first.
      while (!job.cancelled && _foreground.isForeground) {
        level = await _thermal.current();
        if (!level.isHot) break;
        if (job.cancelled || !_foreground.isForeground) break;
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
    return level;
  }

  /// The cool-down gap between chunks: returns after [gap], or earlier when
  /// the job is cancelled or the app leaves the foreground (the caller then
  /// waits for the app). The state stays `running`.
  Future<void> _cooldown(_Job job, Duration gap) async {
    if (gap <= Duration.zero) return;
    final timer = _timer(gap, job.poke);
    try {
      while (timer.isActive && !job.cancelled && _foreground.isForeground) {
        final waiter = Completer<void>();
        job.wake = waiter;
        await waiter.future;
        job.wake = null;
      }
    } finally {
      job.wake = null;
      timer.cancel();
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
  _Job(
    this.id,
    this.feedUrl,
    this.episode,
    this.language,
    this.model,
    this.modelId,
  );

  final String id;
  final Uri feedUrl;
  final Episode episode;
  final String language;

  /// The model's id name, kept in the generated transcript's header.
  final String model;
  final TranscriptionModelId modelId;

  /// The real-time factor known for the model (stored, then updated with every
  /// chunk of this job); null while none is.
  double? factor;

  String get guid => episode.guid;

  TranscriptionHandle? handle;

  /// The chunk being worked on, for the device log.
  String? chunkLabel;
  String? chunkRange;
  Duration? chunkStartedAt;
  var cancelled = false;
  var saving = false;

  /// Audio transcribed at full speed so far, and the time it took.
  var fullSpeedAudio = Duration.zero;
  var fullSpeedWork = Duration.zero;

  /// The chunk runs below full speed (fair).
  var throttled = false;

  /// Completes the pause wait early (a thermal reading arrived or the job was
  /// cancelled).
  Completer<void>? wake;

  void poke() {
    final waiter = wake;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  /// A chunk is inside the engine now.
  var chunkActive = false;

  /// The running chunk was cancelled because the app left the foreground.
  var interrupted = false;

  /// The engine must be disposed and loaded again before the next chunk.
  var needsReload = false;

  /// How many times the app left the foreground during the job.
  var backgrounds = 0;

  Future<void> finished = Future.value();

  /// Working time before the current stretch, and when the current stretch
  /// began (null: not working: before the first chunk or paused).
  Duration activeBefore = Duration.zero;
  Duration? resumedAt;

  Duration activeTime(Duration now) {
    final since = resumedAt;
    return since == null ? activeBefore : activeBefore + (now - since);
  }
}

/// Replaces absolute file paths (POSIX, Windows, `file://`) in [text] with
/// `<path>`, so the device log never carries user or install locations.
String redactPaths(String text) => text.replaceAll(_pathPattern, '<path>');

final _pathPattern = RegExp(
  r'(?:file://)?(?<![\w.])/[^\s\x27",;)\]]+|[A-Za-z]:\\[^\s\x27",;)\]]+',
);
