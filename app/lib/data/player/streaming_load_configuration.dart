import 'package:just_audio/just_audio.dart';

const _ahead = Duration(minutes: 15);

/// Android starts loading again once less than this is left (10 minutes
/// before I1: the connection could sit idle for minutes, and some networks
/// and servers drop idle connections while the screen is off).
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
