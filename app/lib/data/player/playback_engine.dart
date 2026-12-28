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

import 'package:flutter/services.dart' show PlatformException;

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
  /// Whether this engine applies the effects (silence trimming, voice boost)
  /// to what it plays: the effects engine, and Android's standard engine.
  /// The standard engine of iOS does not.
  bool get appliesEffects;

  /// Status changes. Stream errors are playback failures.
  Stream<EngineStatus> get statuses;

  /// Source position, as it moves. Stream errors are playback failures.
  Stream<Duration> get positions;

  /// How far the source is buffered, as it grows (source time). Engines that
  /// load local files only never need to emit. Stream errors are failures.
  Stream<Duration> get bufferedPositions;

  /// Source duration; null while unknown. Stream errors are failures.
  Stream<Duration?> get durations;

  /// Failures reported out of band, as data or as errors.
  Stream<Object> get errors;

  /// Source time removed by the engine (silence trimming) since the current
  /// source was loaded; cumulative, only grows. Engines without effects never
  /// emit.
  ///
  /// Order: an engine reports the removed time **no later than** the
  /// position that includes it (emit this before the [positions] update that
  /// passes the cut, and before any status that stops playback). The
  /// statistics subtract trimmed time from position advances; a trim that
  /// arrives after its advance was counted is corrected only if playback has
  /// not stopped yet (see `ListeningStatsAccumulator`).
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

  /// Abandons the source, also one still loading (a pause can do nothing
  /// then): the platform stops trying to load it and a pending load ends
  /// interrupted. The next load starts afresh.
  Future<void> stop();

  /// Moves to [position] (source time).
  Future<void> seek(Duration position);

  /// Sets the playback speed; pitch is preserved.
  ///
  /// The speed **survives loads**: once set it stays in force for every
  /// later [loadFile] and [loadUrl] on this engine, and the caller does not
  /// repeat it per load (the playback core writes it once per engine). An
  /// implementation whose platform resets the speed on a new source must
  /// re-apply it itself.
  Future<void> setSpeed(double speed);

  /// Sets the output volume, 0.0 (silent) to 1.0 (full; the default), applied
  /// to what plays and to every later source. Like the speed it **survives
  /// loads**: the caller writes it once per engine and the implementation
  /// keeps it in force. It is not the system volume. The sleep timer steps it
  /// down to fade out; engines do no fading of their own.
  Future<void> setVolume(double volume);

  Future<void> dispose();
}

/// An engine whose effects can change while a file plays, without a reload.
abstract interface class LiveEffectsEngine implements PlaybackEngine {
  /// Pushes the effects now in force to the loaded file.
  Future<void> applyEffects();
}

/// An engine that can play a live radio stream and report what it says is
/// playing. Only the standard engine does; a station never plays on the
/// effects engine (local files only).
abstract interface class LiveStreamEngine implements PlaybackEngine {
  /// The title the stream sends along with the audio (ICY `StreamTitle`), as
  /// it changes; null or empty when it sends none. Listened to only while a
  /// station plays.
  Stream<String?> get icyTitles;

  /// Loads the live stream at [url] (HLS when [hls], whatever the URL looks
  /// like), from its live edge. Returns when the source is ready.
  Future<void> loadLive(String url, {bool hls = false});
}

/// The native effects engine's own failure codes (the iOS controller's
/// `EngineFailure` codes that mean the engine itself could not be set up or
/// started). Anything else, such as a refused audio session, is not one.
const _engineFailureCodes = {
  'engine_start_failed',
  'engine_config_failed',
  'engine_exception',
  'engine_error',
  'unsupported_format',
  'output_unavailable',
  'volume_failed',
};

/// Whether [error] says the native effects engine cannot run this source: the
/// standard engine can still play it.
bool isEngineFailure(Object error) =>
    error is PlatformException && _engineFailureCodes.contains(error.code);
