import 'dart:async';

import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/domain/transcription_speed.dart';

/// In-memory [TranscriptionSpeedStore]: [factors] is what the device
/// "measured"; [records] lists every sample the app reported.
class FakeTranscriptionSpeedStore implements TranscriptionSpeedStore {
  FakeTranscriptionSpeedStore([Map<TranscriptionModelId, double>? seed])
    : factors = {...?seed};

  final Map<TranscriptionModelId, double> factors;
  final records = <(TranscriptionModelId, double)>[];
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<Map<TranscriptionModelId, double>> watch() async* {
    yield Map.unmodifiable(factors);
    await for (final _ in _changes.stream) {
      yield Map.unmodifiable(factors);
    }
  }

  @override
  Future<double?> factorOf(TranscriptionModelId id) async => factors[id];

  @override
  Future<double> record(TranscriptionModelId id, double sample) async {
    records.add((id, sample));
    final blended = blendSpeedFactor(factors[id], sample);
    factors[id] = blended;
    _changes.add(null);
    return blended;
  }
}
