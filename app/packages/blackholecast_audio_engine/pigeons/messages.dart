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

/// Commands, Dart to native. A failure is a `PlatformException` whose code is
/// the engine error code (`unsupported` while the native side is a stub).
@HostApi()
abstract class AudioEngineHostApi {
  /// Loads the local file; completes when it is ready, with the source
  /// duration in ms (null when unknown).
  @async
  int? load(String localPath, int startMs);

  void play();

  void pause();

  /// Completes when the engine is at the new position.
  @async
  void seek(int positionMs);

  void setSpeed(double speed);

  void setTrimLevel(EngineTrimLevel level);

  void setBoost(bool enabled);

  void dispose();
}

/// Events, native to Dart.
@FlutterApi()
abstract class AudioEngineEvents {
  void onState(EngineState state);

  /// Source position, about 5 times a second while playing.
  void onPositionMs(int positionMs);

  void onDurationMs(int durationMs);

  /// Source time removed by trimming since the last load; cumulative.
  void onTrimmedMs(int trimmedMs);

  void onError(String code, String message);
}
