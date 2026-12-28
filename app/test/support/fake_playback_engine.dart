import 'dart:async';

import 'package:blackholecast/data/player/playback_engine.dart';

/// [PlaybackEngine] with no audio: loads finish at once with [duration], and
/// the tests drive the streams.
class FakePlaybackEngine implements LiveStreamEngine {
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

  final icyCtl = StreamController<String?>.broadcast();

  /// (url, hls) of every [loadLive].
  final liveLoads = <(String, bool)>[];

  /// Thrown by [loadLive] when set (after recording the load).
  Object? loadLiveError;

  /// Called at the start of every load.
  void Function()? onLoad;
  final speeds = <double>[];
  final volumes = <double>[];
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
  Stream<String?> get icyTitles => icyCtl.stream;

  @override
  Future<void> loadLive(String url, {bool hls = false}) async {
    onLoad?.call();
    liveLoads.add((url, hls));
    await loadGate;
    final error = loadLiveError;
    if (error != null) throw error;
  }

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

  /// Thrown by [play] when set (after counting the call).
  Object? playError;

  @override
  Future<void> play() async {
    playCalls++;
    final error = playError;
    if (error != null) throw error;
  }

  @override
  Future<void> pause() async => pauseCalls++;

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> dispose() async => disposed = true;

  /// Reports "ready and playing" like a started engine.
  Future<void> startedPlaying() async {
    statusCtl.add(const EngineStatus(playing: true));
    await pumpMicrotasks();
  }

  static Future<void> pumpMicrotasks() => Future<void>.delayed(Duration.zero);
}
