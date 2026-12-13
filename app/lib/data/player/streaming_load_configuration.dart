import 'package:just_audio/just_audio.dart';

const _ahead = Duration(minutes: 15);

/// Android refills only once less than this is left, so the radio downloads
/// in bursts of about five minutes instead of topping up every few seconds.
const _refillBelow = Duration(minutes: 10);

/// Only used for streamed episodes, not downloaded files.
const streamingLoadConfiguration = AudioLoadConfiguration(
  androidLoadControl: AndroidLoadControl(
    minBufferDuration: _refillBelow,
    maxBufferDuration: _ahead,
    prioritizeTimeOverSizeThresholds: true,
  ),
  darwinLoadControl: DarwinLoadControl(preferredForwardBufferDuration: _ahead),
);
