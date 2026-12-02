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
