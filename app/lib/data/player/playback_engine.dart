/// The low-level audio operations behind the playback core.
///
/// Everything above this seam (intro and outro skip, speed rules, chapters,
/// pinning, start position, completion) lives in `JustAudioEpisodePlayer` and
/// talks only to a [PlaybackEngine]. Implementations: `JustAudioEngine`, and
/// later the iOS effects engine.
///
/// All positions and durations an engine reports are **source time**: media
/// time of the file, whatever the engine removes (silence) or changes (speed)
/// while playing.
library;

/// What an engine reports about its playback, without any platform type.
class EngineStatus {
  const EngineStatus({
    required this.playing,
    this.loading = false,
    this.completed = false,
  });

  /// The engine was asked to play (it may still be loading).
  final bool playing;

  /// Loading the source or rebuffering.
  final bool loading;

  /// The source played to its end.
  final bool completed;
}

abstract interface class PlaybackEngine {
  /// Status changes. Stream errors are playback failures.
  Stream<EngineStatus> get statuses;

  /// Source position, as it moves. Stream errors are playback failures.
  Stream<Duration> get positions;

  /// Source duration; null while unknown. Stream errors are failures.
  Stream<Duration?> get durations;

  /// Failures reported out of band, as data or as errors.
  Stream<Object> get errors;

  /// Source time removed by the engine (silence trimming) since the current
  /// source was loaded; cumulative, only grows. Engines without effects never
  /// emit.
  Stream<Duration> get trimmed;

  /// Loads the local file at [path], positioned at [start]. Returns the
  /// source duration when known.
  Future<Duration?> loadFile(String path, {Duration? start});

  /// Loads the stream at [url], positioned at [start]. Returns the source
  /// duration when known.
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  });

  /// Starts or continues playing; completes when playback stops.
  Future<void> play();

  Future<void> pause();

  /// Moves to [position] (source time).
  Future<void> seek(Duration position);

  /// Sets the playback speed; pitch is preserved.
  Future<void> setSpeed(double speed);

  Future<void> dispose();
}
