/// Android audio effects on the standard engine (listen-better, E8/E9): silence
/// trimming with levels and voice boost, through ExoPlayer.
///
/// - Voice boost is just_audio's `AndroidLoudnessEnhancer` at
///   [voiceBoostGainDb], switched on and off live.
/// - Silence trimming is ExoPlayer's `SilenceSkippingAudioProcessor`. Stock
///   just_audio only has the on/off switch with fixed parameters, so the app
///   uses the vendored `third_party/just_audio` whose Android side takes the
///   parameters of a [TrimLevel] on a method channel (see its README).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../../domain/playback_effects.dart';
import '../network/platform_http_client.dart';
import 'streaming_load_configuration.dart';

/// Target gain of the loudness enhancer while voice boost is on.
///
/// +6 dB is about twice as loud; the enhancer limits peaks, so quiet voices
/// come up without clipping loud ones. A fixed value for now (there is no
/// setting for it).
const voiceBoostGainDb = 6.0;

/// How ExoPlayer's silence skipping behaves.
///
/// Silence that lasts at least [minimumSilence] is shortened: a pause keeps
/// `min(length × retentionRatio, maxSilenceToKeep)`.
class SkipSilenceParameters {
  const SkipSilenceParameters({
    required this.minimumSilence,
    required this.retentionRatio,
    required this.maxSilenceToKeep,
  });

  final Duration minimumSilence;
  final double retentionRatio;
  final Duration maxSilenceToKeep;

  /// The parameters of a trim level, matching the iOS engine (L4/E5): Light
  /// keeps 0.35 s of pauses of 0.6 s or more, Medium 0.2 s of pauses of 0.4 s
  /// or more, Strong 0.1 s of pauses of 0.25 s or more. The ratio is 1, so
  /// the kept length is the cap. Null for [TrimLevel.off].
  static SkipSilenceParameters? forLevel(TrimLevel level) => switch (level) {
    TrimLevel.off => null,
    TrimLevel.light => const SkipSilenceParameters(
      minimumSilence: Duration(milliseconds: 600),
      retentionRatio: 1,
      maxSilenceToKeep: Duration(milliseconds: 350),
    ),
    TrimLevel.medium => const SkipSilenceParameters(
      minimumSilence: Duration(milliseconds: 400),
      retentionRatio: 1,
      maxSilenceToKeep: Duration(milliseconds: 200),
    ),
    TrimLevel.strong => const SkipSilenceParameters(
      minimumSilence: Duration(milliseconds: 250),
      retentionRatio: 1,
      maxSilenceToKeep: Duration(milliseconds: 100),
    ),
  };

  @override
  bool operator ==(Object other) =>
      other is SkipSilenceParameters &&
      other.minimumSilence == minimumSilence &&
      other.retentionRatio == retentionRatio &&
      other.maxSilenceToKeep == maxSilenceToKeep;

  @override
  int get hashCode =>
      Object.hash(minimumSilence, retentionRatio, maxSilenceToKeep);

  @override
  String toString() =>
      'SkipSilenceParameters($minimumSilence, $retentionRatio, '
      '$maxSilenceToKeep)';
}

/// What the engine needs from the platform's audio effects.
abstract interface class AndroidEffects {
  /// Turns the loudness enhancer on or off (at [voiceBoostGainDb]).
  Future<void> setBoost(bool enabled);

  /// Turns silence skipping on or off.
  Future<void> setSkipSilence(bool enabled);

  /// Sets how silence is skipped. It takes hold at the next flush of the
  /// audio pipeline: a new source, or [flushPipeline].
  Future<void> setSkipSilenceParameters(SkipSilenceParameters parameters);

  /// Forces the pipeline flush that applies new parameters to the loaded
  /// source, without changing the position. Does nothing when nothing is
  /// loaded.
  Future<void> flushPipeline();

  /// Silence removed since the player started; only grows.
  Future<Duration> skippedSilence();
}

/// [AndroidEffects] over the vendored just_audio.
class JustAudioAndroidEffects implements AndroidEffects {
  JustAudioAndroidEffects({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(silenceChannelName) {
    _enhancer.setTargetGain(voiceBoostGainDb);
  }

  /// The method channel registered by the vendored plugin.
  static const silenceChannelName = 'com.blackholecast.just_audio.silence';

  final MethodChannel _channel;
  final _enhancer = AndroidLoudnessEnhancer();

  /// The player to play with: its pipeline carries the loudness enhancer.
  /// Interruptions belong to the app's audio session, not to just_audio.
  late final AudioPlayer player = AudioPlayer(
    handleInterruptions: false,
    streamingLoadConfiguration: streamingLoadConfiguration,
    useProxyForRequestHeaders: useAudioProxyForHeaders(),
    audioPipeline: AudioPipeline(androidAudioEffects: [_enhancer]),
  );

  @override
  Future<void> setBoost(bool enabled) => _enhancer.setEnabled(enabled);

  @override
  Future<void> setSkipSilence(bool enabled) =>
      player.setSkipSilenceEnabled(enabled);

  @override
  Future<void> setSkipSilenceParameters(SkipSilenceParameters parameters) =>
      _channel.invokeMethod<void>('setSkipSilenceParameters', {
        'minimumSilenceDurationUs': parameters.minimumSilence.inMicroseconds,
        'silenceRetentionRatio': parameters.retentionRatio,
        'maxSilenceToKeepDurationUs':
            parameters.maxSilenceToKeep.inMicroseconds,
      });

  @override
  Future<void> flushPipeline() async {
    final state = player.processingState;
    if (state != ProcessingState.ready && state != ProcessingState.buffering) {
      return;
    }
    await player.seek(player.position);
  }

  @override
  Future<Duration> skippedSilence() async {
    final us = await _channel.invokeMethod<int>('getSkippedSilenceUs');
    return Duration(microseconds: us ?? 0);
  }
}
