import 'dart:async';

import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';

/// [AudioEngineChannel] with no native side: records the commands in
/// [calls] and the tests push events with [emit].
class FakeAudioEngineChannel implements AudioEngineChannel {
  final _events = StreamController<AudioEngineEvent>.broadcast(sync: true);

  /// Every command, as `name` or `name(args)`.
  final calls = <String>[];

  /// What [load] returns.
  Duration? loadDuration = const Duration(minutes: 10);

  /// Thrown by [load] when set (after recording it).
  Object? loadError;

  /// Thrown by [play] when set (after recording it).
  Object? playError;

  /// Thrown by [dispose] when set (after recording it).
  Object? disposeError;

  var disposed = false;

  bool get hasListeners => _events.hasListener;

  void emit(AudioEngineEvent event) => _events.add(event);

  @override
  Stream<AudioEngineEvent> get events => _events.stream;

  @override
  Future<Duration?> load(String localPath, Duration start) async {
    calls.add('load($localPath, ${start.inMilliseconds})');
    final error = loadError;
    if (error != null) throw error;
    return loadDuration;
  }

  @override
  Future<void> play() async {
    calls.add('play');
    final error = playError;
    if (error != null) throw error;
  }

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek(${position.inMilliseconds})');

  @override
  Future<void> setSpeed(double speed) async => calls.add('setSpeed($speed)');

  @override
  Future<void> setTrimLevel(EngineTrimLevel level) async =>
      calls.add('setTrimLevel(${level.name})');

  @override
  Future<void> setBoost(bool enabled) async => calls.add('setBoost($enabled)');

  @override
  Future<void> setVolume(double volume) async =>
      calls.add('setVolume($volume)');

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    disposed = true;
    final error = disposeError;
    if (error != null) throw error;
  }
}
