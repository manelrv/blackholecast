import 'dart:async';

import 'package:just_audio/just_audio.dart';

import 'playback_engine.dart';

/// [PlaybackEngine] over just_audio: no effects, source time is the
/// platform's own.
class JustAudioEngine implements PlaybackEngine {
  JustAudioEngine([AudioPlayer? audio]) : _audio = audio ?? AudioPlayer();

  final AudioPlayer _audio;

  @override
  Stream<EngineStatus> get statuses => _audio.playerStateStream.map((s) {
    final completed = s.processingState == ProcessingState.completed;
    return EngineStatus(
      playing: s.playing && !completed,
      completed: completed,
      loading:
          s.processingState == ProcessingState.loading ||
          s.processingState == ProcessingState.buffering,
    );
  });

  @override
  Stream<Duration> get positions => _audio.positionStream;

  @override
  Stream<Duration?> get durations => _audio.durationStream;

  /// The playback event stream only matters for its errors; just_audio also
  /// reports failures as data on its error stream.
  @override
  Stream<Object> get errors {
    late StreamController<Object> out;
    final subs = <StreamSubscription<Object?>>[];
    out = StreamController<Object>(
      sync: true,
      onListen: () {
        void forward(Object e, [StackTrace? _]) => out.add(e);
        subs
          ..add(_audio.playbackEventStream.listen((_) {}, onError: forward))
          ..add(_audio.errorStream.listen(forward, onError: forward));
      },
      onCancel: () async {
        for (final sub in subs) {
          await sub.cancel();
        }
        subs.clear();
      },
    );
    return out.stream;
  }

  @override
  Stream<Duration> get trimmed => const Stream.empty();

  @override
  Future<Duration?> loadFile(String path, {Duration? start}) =>
      _audio.setFilePath(path, initialPosition: start);

  @override
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  }) => _audio.setUrl(url, headers: headers, initialPosition: start);

  @override
  Future<void> play() => _audio.play();

  @override
  Future<void> pause() => _audio.pause();

  @override
  Future<void> seek(Duration position) => _audio.seek(position);

  @override
  Future<void> setSpeed(double speed) => _audio.setSpeed(speed);

  @override
  Future<void> dispose() => _audio.dispose();
}
