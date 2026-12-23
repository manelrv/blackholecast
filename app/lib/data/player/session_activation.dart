import 'package:flutter/foundation.dart';

/// Whether [platform] has an `AVAudioSession` that the app must keep active
/// itself (iOS, macOS). On the others just_audio already asks for audio focus
/// before every play.
bool _hasDarwinSession(TargetPlatform platform) =>
    platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;

/// How an engine activates the audio session before it plays: [activate] on
/// iOS and macOS, null elsewhere. It returns false when the session cannot
/// be activated (another app holds a non-mixable one); the engine then does
/// not play.
Future<bool> Function()? sessionActivation(
  TargetPlatform platform,
  Future<bool> Function() activate,
) => _hasDarwinSession(platform) ? activate : null;

/// The stream that tells the media services were reset (iOS and macOS), read
/// from [source]; null on the other platforms, where it never happens.
Stream<void>? sessionResets(
  TargetPlatform platform,
  Stream<void> Function() source,
) => _hasDarwinSession(platform) ? source() : null;
