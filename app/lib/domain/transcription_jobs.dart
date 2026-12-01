/// The job that transcribes one downloaded episode on the device (D34, T4 of
/// `odd/tasks/on-device-transcription.md`, S3, S4, S7, S9): its state, the
/// thermal reading it pauses on, and the language rule.
///
/// Pure Dart: the runner is `data/transcription/engine_transcription_jobs.dart`.
library;

import 'podcast.dart' show Episode;
import 'transcription_model.dart';

/// How hot the device is, from the platform's own thermal reading (iOS and
/// macOS `ProcessInfo.thermalState`, Android `PowerManager` thermal status on
/// API 29+). Ordered: a higher level is hotter.
enum ThermalLevel {
  /// The platform cannot tell (Android before API 29, Linux, Windows, a
  /// failing channel). Never pauses a job.
  unknown,
  nominal,
  fair,
  serious,
  critical;

  /// S9: serious and critical pause a job; fair and lower let it run.
  bool get isHot => this == serious || this == critical;
}

/// How a job paces its chunks at a thermal level (S9): see [thermalPaceFor].
class ThermalPace {
  const ThermalPace({required this.threadDivisor, required this.gapFactor});

  /// The engine runs with this fraction of its full thread count: 1 is full
  /// speed, 2 is half.
  final int threadDivisor;

  /// After a chunk the job idles for the chunk's measured duration times this
  /// (0: no gap; 1: about a 50 % duty cycle).
  final double gapFactor;

  /// Slower than full speed, to let the phone cool down.
  bool get throttled => threadDivisor > 1 || gapFactor > 0;

  /// Threads for an engine whose full speed is [full]; at least one.
  int threadsFor(int full) =>
      full ~/ threadDivisor < 1 ? 1 : full ~/ threadDivisor;

  /// Nominal (and unknown): as fast as possible.
  static const full = ThermalPace(threadDivisor: 1, gapFactor: 0);

  /// Fair: half the threads and a cool-down gap as long as each chunk took.
  static const reduced = ThermalPace(threadDivisor: 2, gapFactor: 1);
}

/// The pace a job runs at, read before each chunk: nominal and unknown full
/// speed; fair [ThermalPace.reduced]. Serious and critical pause the job
/// (S9), so a chunk that still starts on one of them (it heated up in
/// between) runs reduced.
ThermalPace thermalPaceFor(ThermalLevel level) => switch (level) {
  ThermalLevel.unknown || ThermalLevel.nominal => ThermalPace.full,
  ThermalLevel.fair ||
  ThermalLevel.serious ||
  ThermalLevel.critical => ThermalPace.reduced,
};

/// Reads the device's thermal state.
abstract interface class ThermalMonitor {
  /// The level now. Never throws ([ThermalLevel.unknown] on failure).
  Future<ThermalLevel> current();

  /// The level again whenever it may have changed (on every change, and at
  /// least every 30 seconds while someone listens). Never errors.
  Stream<ThermalLevel> watch();
}

/// Whether the app is in the foreground. iOS refuses GPU (Metal) work from a
/// backgrounded app and aborts it ("BackgroundExecutionNotPermitted"), which
/// leaves the engine unusable, so a job only runs while this is true (S3).
abstract interface class TranscriptionForeground {
  /// True while the app can use the GPU.
  bool get isForeground;

  /// The new value on every change. Never errors.
  Stream<bool> get changes;
}

enum TranscriptionJobPhase {
  /// Nothing is running and nothing is held (also: after a cancel).
  idle,

  /// Working through the chunks.
  running,

  /// Stopped between chunks because the device is hot (S9); resumes by itself
  /// at fair or lower. Everything done so far is kept.
  pausedHot,

  /// Stopped because the app left the foreground (S3). The chunk that was
  /// running is cancelled and starts again from its beginning when the app
  /// returns; everything finished before is kept.
  pausedBackground,

  /// Ended with an error; nothing was saved. See
  /// [TranscriptionJobState.failure].
  failed,

  /// The transcript is saved beside the download and indexed.
  done,
}

/// Why a job failed (the reason shown by the sheet; [detail] is for logs).
enum TranscriptionJobFailure {
  /// The model file is missing, truncated or not a ggml model.
  modelInvalid,

  /// The audio file is missing or could not be decoded.
  audioUnreadable,

  /// The platform cannot decode this audio format.
  audioUnsupported,

  /// The engine ran and failed, or the request was invalid.
  engineFailed,

  /// This device cannot run the engine.
  unsupportedDevice,

  /// The episode was transcribed but no speech was found.
  noText,

  /// The transcript could not be saved beside the download (the download was
  /// removed meanwhile, the disk is full...).
  saveFailed,

  /// The download or the model went away while the job was running.
  inputsGone,
}

/// The state of the job of one episode.
class TranscriptionJobState {
  const TranscriptionJobState.idle()
    : phase = TranscriptionJobPhase.idle,
      progress = 0,
      chunk = 0,
      chunkCount = 0,
      remaining = null,
      throttled = false,
      failure = null,
      detail = '';

  const TranscriptionJobState.running({
    required this.progress,
    required this.chunk,
    required this.chunkCount,
    this.remaining,
    this.throttled = false,
  }) : phase = TranscriptionJobPhase.running,
       failure = null,
       detail = '';

  const TranscriptionJobState.pausedHot({
    required this.progress,
    required this.chunk,
    required this.chunkCount,
    this.remaining,
  }) : phase = TranscriptionJobPhase.pausedHot,
       throttled = false,
       failure = null,
       detail = '';

  const TranscriptionJobState.pausedBackground({
    required this.progress,
    required this.chunk,
    required this.chunkCount,
    this.remaining,
  }) : phase = TranscriptionJobPhase.pausedBackground,
       throttled = false,
       failure = null,
       detail = '';

  const TranscriptionJobState.failed(this.failure, [this.detail = ''])
    : phase = TranscriptionJobPhase.failed,
      progress = 0,
      chunk = 0,
      chunkCount = 0,
      remaining = null,
      throttled = false;

  const TranscriptionJobState.done()
    : phase = TranscriptionJobPhase.done,
      progress = 1,
      chunk = 0,
      chunkCount = 0,
      remaining = null,
      throttled = false,
      failure = null,
      detail = '';

  final TranscriptionJobPhase phase;

  /// 0 to 1 over the whole episode (audio time done over audio time total).
  final double progress;

  /// The chunk being worked on, 1-based; with [chunkCount] "chunk 3 of 12".
  /// Zero when not running or paused, and while a running job is still
  /// preparing (loading the model, measuring the audio).
  final int chunk;
  final int chunkCount;

  /// Estimated time left from the speed measured so far (working time only,
  /// not pauses); null until there is a measurement.
  final Duration? remaining;

  /// Running slower than full speed (fewer threads, gaps between chunks) so
  /// the phone does not heat up; the state stays `running`.
  final bool throttled;

  final TranscriptionJobFailure? failure;
  final String detail;

  bool get isActive =>
      phase == TranscriptionJobPhase.running ||
      phase == TranscriptionJobPhase.pausedHot ||
      phase == TranscriptionJobPhase.pausedBackground;

  @override
  bool operator ==(Object other) =>
      other is TranscriptionJobState &&
      other.phase == phase &&
      other.progress == progress &&
      other.chunk == chunk &&
      other.chunkCount == chunkCount &&
      other.remaining == remaining &&
      other.throttled == throttled &&
      other.failure == failure &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(
    phase,
    progress,
    chunk,
    chunkCount,
    remaining,
    throttled,
    failure,
    detail,
  );

  @override
  String toString() => switch (phase) {
    TranscriptionJobPhase.running ||
    TranscriptionJobPhase.pausedHot ||
    TranscriptionJobPhase.pausedBackground =>
      'TranscriptionJobState($phase, $chunk/$chunkCount, '
          '${progress.toStringAsFixed(3)}, $remaining)',
    TranscriptionJobPhase.failed => 'TranscriptionJobState(failed, $failure)',
    _ => 'TranscriptionJobState($phase)',
  };
}

/// What [TranscriptionJobs.start] answered.
enum TranscriptionStart {
  /// The job runs.
  started,

  /// This episode already has a running or paused job; nothing changed.
  alreadyRunning,

  /// Another episode is being transcribed (one at a time, MVP): refused, not
  /// queued, and the other job is untouched.
  busy,

  /// The episode is not downloaded (S3: only downloaded episodes).
  notDownloaded,

  /// The chosen model is not downloaded and verified.
  modelNotReady,

  /// The language is not one whisper knows (see [whisperLanguageCode]).
  unsupportedLanguage,
}

/// Transcribes downloaded episodes on the device, one at a time.
///
/// The job runs while the app is in the foreground ([TranscriptionForeground]; S3): it
/// pauses when the app leaves it and continues when it returns. There is no
/// wakelock and no background service in this slice.
abstract interface class TranscriptionJobs {
  /// The state of the episode's job: the current one on listen, then every
  /// change. Episodes without a job are idle.
  Stream<TranscriptionJobState> watch(Uri feedUrl, String guid);

  TranscriptionJobState stateOf(Uri feedUrl, String guid);

  /// The episode being transcribed (running or paused), if any.
  ({Uri feedUrl, String guid})? get active;

  /// Starts the job of the downloaded [episode] with model [modelId],
  /// speaking [language] (a whisper code; see [whisperLanguageFor]). Does not
  /// wait for the work: the state stream reports it.
  Future<TranscriptionStart> start(
    Uri feedUrl,
    Episode episode, {
    required TranscriptionModelId modelId,
    required String language,
  });

  /// Stops the episode's job now (S7): the running chunk is cancelled,
  /// everything done is discarded, nothing is saved and the state goes back
  /// to idle. Completes when it has stopped. Does nothing without a running
  /// or paused job.
  Future<void> cancel(Uri feedUrl, String guid);

  /// Back to idle from failed or done (after the UI has shown the outcome).
  void dismiss(Uri feedUrl, String guid);
}

/// The whisper language codes (whisper.cpp `whisper_lang_id`).
const whisperLanguageCodes = <String>{
  'en', 'zh', 'de', 'es', 'ru', 'ko', 'fr', 'ja', 'pt', 'tr', 'pl', 'ca', //
  'nl', 'ar', 'sv', 'it', 'id', 'hi', 'fi', 'vi', 'he', 'uk', 'el', 'ms',
  'cs', 'ro', 'da', 'hu', 'ta', 'no', 'th', 'ur', 'hr', 'bg', 'lt', 'la',
  'mi', 'ml', 'cy', 'sk', 'te', 'fa', 'lv', 'bn', 'sr', 'az', 'sl', 'kn',
  'et', 'mk', 'br', 'eu', 'is', 'hy', 'ne', 'mn', 'bs', 'kk', 'sq', 'sw',
  'gl', 'mr', 'pa', 'si', 'km', 'sn', 'yo', 'so', 'af', 'oc', 'ka', 'be',
  'tg', 'sd', 'gu', 'am', 'yi', 'lo', 'uz', 'fo', 'ht', 'ps', 'tk', 'nn',
  'mt', 'sa', 'lb', 'my', 'bo', 'tl', 'mg', 'as', 'tt', 'haw', 'ln', 'ha',
  'ba', 'jw', 'su',
};

/// Old or alternative primary subtags of the same language.
const _languageAliases = <String, String>{
  'nb': 'no', // Norwegian Bokmål
  'iw': 'he', // old Hebrew code
  'in': 'id', // old Indonesian code
  'jv': 'jw', // Javanese: whisper uses the old code
  'fil': 'tl', // Filipino
  'ji': 'yi',
};

/// The whisper code for a BCP 47 [tag] (`es-MX`, `ca_ES`, `CA`): its primary
/// subtag, case and `_` ignored, with the common aliases; null when whisper
/// does not know it or the tag is empty.
String? whisperLanguageCode(String? tag) {
  final primary = (tag ?? '')
      .trim()
      .toLowerCase()
      .replaceAll('_', '-')
      .split('-')
      .first;
  if (primary.isEmpty) return null;
  final code = _languageAliases[primary] ?? primary;
  return whisperLanguageCodes.contains(code) ? code : null;
}

/// The language to transcribe a podcast in: its feed language, else the app's
/// locale. Null when neither is one whisper knows: the sheet then asks (the
/// engine never auto-detects).
String? whisperLanguageFor({String? feedLanguage, String? appLocale}) =>
    whisperLanguageCode(feedLanguage) ?? whisperLanguageCode(appLocale);
