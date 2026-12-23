import 'package:just_audio/just_audio.dart';

const _ahead = Duration(minutes: 15);

/// Android refills once less than this is left: a top-up about every minute
/// instead of every few seconds (battery), so the connection rarely idles
/// long (some networks and servers drop idle connections while the screen is
/// off, I1).
const _refillBelow = Duration(minutes: 14);

/// Only used for streamed episodes, not downloaded files.
const streamingLoadConfiguration = AudioLoadConfiguration(
  androidLoadControl: AndroidLoadControl(
    minBufferDuration: _refillBelow,
    maxBufferDuration: _ahead,
    prioritizeTimeOverSizeThresholds: true,
  ),
  darwinLoadControl: DarwinLoadControl(preferredForwardBufferDuration: _ahead),
);
