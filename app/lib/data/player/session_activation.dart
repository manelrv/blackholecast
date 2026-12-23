import 'package:flutter/foundation.dart';

/// The session handling here is iOS only: it is the platform whose
/// `AVAudioSession` the app keeps active itself and whose media services can
/// be reset (the pinned `audio_session` has no `AVAudioSession` on macOS).
/// Everywhere else nothing is added and playback starts as before.
bool _isIos(TargetPlatform platform) => platform == TargetPlatform.iOS;

/// How an engine activates the audio session before it plays: [activate] on
/// iOS, null elsewhere. It returns false when the session cannot be
/// activated (another app holds a non-mixable one); the engine then does not
/// play.
Future<bool> Function()? sessionActivation(
  TargetPlatform platform,
  Future<bool> Function() activate,
) => _isIos(platform) ? activate : null;

/// The stream that tells the media services were reset (iOS), read from
/// [source]; null on the other platforms, where [source] is never read.
Stream<void>? sessionResets(
  TargetPlatform platform,
  Stream<void> Function() source,
) => _isIos(platform) ? source() : null;
