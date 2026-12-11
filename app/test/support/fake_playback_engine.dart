import 'dart:async';

import 'package:blackholecast/data/player/playback_engine.dart';

/// [PlaybackEngine] with no audio: loads finish at once with [duration], and
/// the tests drive the streams.
class FakePlaybackEngine implements PlaybackEngine {
  FakePlaybackEngine(this.name, {this.duration = const Duration(minutes: 10)});

  final String name;
  Duration? duration;

  @override
  bool appliesEffects = false;

  final statusCtl = StreamController<EngineStatus>.broadcast();
  final positionCtl = StreamController<Duration>.broadcast();
  final bufferedCtl = StreamController<Duration>.broadcast();
  final durationCtl = StreamController<Duration?>.broadcast();
  final errorCtl = StreamController<Object>.broadcast();
  final trimmedCtl = StreamController<Duration>.broadcast();

  /// ('file' | 'url', path or url, start).
  final loads = <(String, String, Duration?)>[];

  /// Called at the start of every load.
  void Function()? onLoad;
  final speeds = <double>[];
  final seeks = <Duration>[];
  var playCalls = 0;
  var pauseCalls = 0;
  var stopCalls = 0;
  var disposed = false;

  /// When set, loads wait for it to complete.
  Future<void>? loadGate;

  /// Thrown by [loadFile] when set (after recording the load).
  Object? loadFileError;

  @override
  Stream<EngineStatus> get statuses => statusCtl.stream;
  @override
  Stream<Duration> get positions => positionCtl.stream;
  @override
  Stream<Duration> get bufferedPositions => bufferedCtl.stream;
  @override
  Stream<Duration?> get durations => durationCtl.stream;
  @override
  Stream<Object> get errors => errorCtl.stream;
  @override
  Stream<Duration> get trimmed => trimmedCtl.stream;

  @override
  Future<Duration?> loadFile(String path, {Duration? start}) async {
    onLoad?.call();
    loads.add(('file', path, start));
    await loadGate;
    final error = loadFileError;
    if (error != null) throw error;
    return duration;
  }

  @override
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  }) async {
    onLoad?.call();
    loads.add(('url', url, start));
    await loadGate;
    return duration;
  }

  @override
  Future<void> play() async => playCalls++;

  @override
  Future<void> pause() async => pauseCalls++;

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);

  @override
  Future<void> dispose() async => disposed = true;

  /// Reports "ready and playing" like a started engine.
  Future<void> startedPlaying() async {
    statusCtl.add(const EngineStatus(playing: true));
    await pumpMicrotasks();
  }

  static Future<void> pumpMicrotasks() => Future<void>.delayed(Duration.zero);
}
