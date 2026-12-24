// Pigeon schema of the native audio engine. Regenerate with
//   dart run pigeon --input pigeons/messages.dart
// (see README.md); the outputs are committed and CI fails when stale.
//
// Every position and duration is SOURCE time in milliseconds: media time of
// the file, whatever the engine removes (silence) or changes (speed).
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    dartOptions: DartOptions(),
    swiftOut: 'ios/blackholecast_audio_engine/Sources/blackholecast_audio_engine/Messages.g.swift',
    dartPackageName: 'blackholecast_audio_engine',
  ),
)
/// Playback state of the engine.
enum EngineState { loading, ready, playing, paused, completed, error }

/// Silence trimming strength.
enum EngineTrimLevel { off, light, medium, strong }

/// Commands, Dart to native. All are `@async`: the native side runs them on
/// its own queue and never blocks the platform thread.
///
/// ORDER: the platform starts each call in its own task, so calls can reach
/// native code swapped. Every command therefore carries `session` (one per
/// Dart-side channel, increasing) and `seq` (0, 1, 2, ... in the order the
/// commands are made); native applies them in `seq` order, holding back any
/// that arrive early. A failure is a
/// `PlatformException` whose code is the engine error code (`file_not_found`,
/// `file_open_failed`, `file_empty`, `no_source`, `engine_start_failed`,
/// `disposed`, ...).
@HostApi()
abstract class AudioEngineHostApi {
  /// Loads the local file, paused at `startMs`; completes when it is ready,
  /// with the source duration in ms (null when unknown).
  @async
  int? load(int session, int seq, String localPath, int startMs);

  @async
  void play(int session, int seq);

  @async
  void pause(int session, int seq);

  /// Completes when the engine is at the new position. A position inside a
  /// silence the engine already cut lands on the next kept frame.
  @async
  void seek(int session, int seq, int positionMs);

  /// Pitch is preserved. The speed stays in force across loads.
  @async
  void setSpeed(int session, int seq, double speed);

  /// Takes effect at once, without a reload: the lookahead is rebuilt from
  /// the current source position.
  @async
  void setTrimLevel(int session, int seq, EngineTrimLevel level);

  @async
  void setBoost(int session, int seq, bool enabled);

  /// Output volume, 0.0 to 1.0 (clamped); stays in force across loads.
  @async
  void setVolume(int session, int seq, double volume);

  @async
  void dispose(int session, int seq);
}

/// Events, native to Dart.
@FlutterApi()
abstract class AudioEngineEvents {
  void onState(EngineState state);

  /// Source position, about 5 times a second while playing.
  void onPositionMs(int positionMs);

  void onDurationMs(int durationMs);

  /// Source time removed by trimming since the last load; cumulative. Sent
  /// before the position that includes it, and before a state that stops
  /// playback.
  void onTrimmedMs(int trimmedMs);

  /// A failure while playing (a failing command throws instead).
  void onError(String code, String message);
}
