/// How fast this device transcribes (android-transcription T3): the measured
/// real-time factor per model (processing time / audio time), the weight new
/// samples get, and what the estimate and the "slower than the audio" test are.
///
/// Pure Dart: the store is `data/transcription/transcription_speed_store.dart`.
library;

import 'transcription_model.dart';

/// The weight of a new sample in the factor kept for a model (EWMA).
const speedSampleWeight = 0.3;

/// The factor after one more [sample]: the sample itself when there was none,
/// else `previous * 0.7 + sample * 0.3`.
double blendSpeedFactor(double? previous, double sample) => previous == null
    ? sample
    : previous * (1 - speedSampleWeight) + sample * speedSampleWeight;

/// A sample above this factor (50x slower than the audio) is a measurement
/// error, never a device speed (a clock jump, a stalled process).
const maxSpeedSample = 50.0;

/// Whether [sample] (processing ms / audio ms) may feed the stored factor:
/// finite, positive and not above [maxSpeedSample].
bool isPlausibleSpeedSample(double sample) =>
    sample.isFinite && sample > 0 && sample <= maxSpeedSample;

/// Time since some fixed start, from a monotonic source: the wall clock can
/// jump (a correction, a time zone), so every measured duration comes from
/// here and never from `DateTime.now`.
typedef ElapsedClock = Duration Function();

/// An [ElapsedClock] over a running [Stopwatch].
ElapsedClock stopwatchClock() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}

/// Audio that a job must have transcribed at full speed before its own pace
/// may correct the stored factor in the estimate.
const liveEstimateMinimumAudio = Duration(seconds: 60);

/// How far (relative) the job's live pace may differ from the stored factor
/// before the live pace replaces it in the estimate.
const liveEstimateTolerance = 0.25;

/// The factor the estimate of a running job uses: the stored [stored] one
/// seeds it; once the job has transcribed [liveEstimateMinimumAudio] at full
/// speed, a [live] pace (processing / audio of this job) that differs from it
/// by more than [liveEstimateTolerance] replaces it, otherwise the stored one
/// stays (a stable estimate while the device runs as measured). A live pace
/// that is not plausible is ignored.
double estimateFactor({
  required double stored,
  double? live,
  required Duration liveAudio,
}) {
  if (live == null ||
      liveAudio < liveEstimateMinimumAudio ||
      !isPlausibleSpeedSample(live)) {
    return stored;
  }
  return (live - stored).abs() > stored * liveEstimateTolerance ? live : stored;
}

/// How long transcribing [audio] takes at [factor].
Duration estimateTranscription(Duration audio, double factor) =>
    Duration(microseconds: (audio.inMicroseconds * factor).round());

/// The device is slower than the audio: transcribing takes longer than
/// listening.
bool isSlowFactor(double factor) => factor > 1.0;

/// The measured factor per model, local to this device (never synced: it
/// describes this hardware).
abstract interface class TranscriptionSpeedStore {
  /// The factors known now, then every change.
  Stream<Map<TranscriptionModelId, double>> watch();

  /// The factor of [id]; null while none was measured.
  Future<double?> factorOf(TranscriptionModelId id);

  /// Blends [sample] (processing ms / audio ms) into the factor of [id] and
  /// returns the new factor. A sample that is not a positive finite number
  /// changes nothing and returns the current factor (or the sample itself when
  /// there is none, without storing it).
  Future<double> record(TranscriptionModelId id, double sample);
}
