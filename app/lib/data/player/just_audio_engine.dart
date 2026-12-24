import 'dart:async';
import 'dart:developer' as developer;

import 'package:just_audio/just_audio.dart';

import '../../domain/playback_effects.dart';
import '../network/platform_http_client.dart';
import 'android_effects.dart';
import 'playback_engine.dart';

/// [PlaybackEngine] over just_audio; source time is the platform's own.
///
/// With [android] and [effects] (Android only) the effects in force are
/// applied to the player and follow the source live: voice boost and silence
/// trimming (see `android_effects.dart`). A change of trim level reaches the
/// episode that is playing with a flush of the audio pipeline (a seek to the
/// same position, no reload; bounded by [flushTimeout]). The time ExoPlayer removes is reported as
/// [trimmed].
///
/// With [activateSession] (iOS only) every [play] activates the audio
/// session first: just_audio skips its own activation when it already
/// believes it plays, which leaves Play silent after iOS deactivated the
/// session.
class JustAudioEngine implements LiveStreamEngine {
  JustAudioEngine({
    AudioPlayer? audio,
    AndroidEffects? android,
    PlaybackEffectsSource? effects,
    this.flushTimeout = const Duration(seconds: 2),
    this.activateSession,
  }) : assert(
         (android == null) == (effects == null),
         'android and effects go together',
       ),
       _audio =
           audio ??
           AudioPlayer(useProxyForRequestHeaders: useAudioProxyForHeaders()),
       _android = android,
       _effects = effects {
    if (android != null) {
      unawaited(_applyEffects());
      _effectsSub = effects!.changes.listen((_) => _applyEffects());
    }
  }

  /// How long a change of level waits for the pipeline flush it asks for
  /// (a seek that only completes once the player is ready again). Past it the
  /// flush is left to finish on its own and the next setting goes ahead.
  final Duration flushTimeout;

  /// Activates the audio session; false when it cannot be. Null where
  /// just_audio's own focus request is enough (Android, Windows, Linux).
  final Future<bool> Function()? activateSession;

  final AudioPlayer _audio;
  final AndroidEffects? _android;

  @override
  bool get appliesEffects => _android != null;

  final PlaybackEffectsSource? _effects;
  StreamSubscription<PlaybackEffects>? _effectsSub;

  // Effects now on the platform; null when not applied yet.
  bool? _boostApplied;
  bool? _skipApplied;
  SkipSilenceParameters? _paramsApplied;
  Future<void> _applying = Future.value();

  final _trimmed = StreamController<Duration>.broadcast(sync: true);
  Duration _trimBase = Duration.zero;
  Duration _trimReported = Duration.zero;
  // Bumped by every load; readings that started under an older one are void.
  var _loadGeneration = 0;
  var _baselineReady = true;
  var _trimActive = false;
  var _disposed = false;

  /// The loaded source is a live stream (D52): silence trimming is off for it
  /// (it would drop live audio, and there is no timeline to shorten); voice
  /// boost stays as set.
  var _live = false;

  /// Applies the effects in force; calls queue up, so the last one wins.
  Future<void> _applyEffects() {
    final android = _android;
    if (android == null) return Future.value();
    return _applying = _applying.then((_) async {
      if (_disposed) return;
      final wanted = _effects!.current;
      final params = _live ? null : SkipSilenceParameters.forLevel(wanted.trim);
      try {
        if (_boostApplied != wanted.boost) {
          await android.setBoost(wanted.boost);
          _boostApplied = wanted.boost;
        }
        final skip = params != null;
        final wasActive = _trimActive;
        _trimActive = skip;
        var flush = false;
        if (params != null && params != _paramsApplied) {
          await android.setSkipSilenceParameters(params);
          _paramsApplied = params;
          flush = true;
        }
        if (_skipApplied != skip) {
          await android.setSkipSilence(skip);
          _skipApplied = skip;
          flush = flush || skip;
        }
        // Polling stops with trimming: take what is left first.
        if (wasActive && !skip) await _readTrimmed();
        // New parameters reach the loaded source at the next pipeline flush.
        // A flush that does not come back must not hold the next setting.
        if (flush) {
          await android.flushPipeline().timeout(flushTimeout, onTimeout: () {});
        }
      } on Object catch (e, st) {
        // An effect that cannot be applied must not stop the playback.
        developer.log(
          'Android audio effects not applied',
          name: 'JustAudioEngine',
          error: e,
          stackTrace: st,
        );
      }
    });
  }

  /// Reads the removed silence and reports what is new since the source
  /// loaded.
  Future<void> _pollTrimmed() async {
    if (!_trimActive) return;
    await _readTrimmed();
  }

  Future<void> _readTrimmed() async {
    final android = _android;
    if (android == null || _disposed || !_baselineReady) return;
    final generation = _loadGeneration;
    try {
      final reading = await android.skippedSilence();
      if (generation != _loadGeneration || !_baselineReady) return;
      final total = reading - _trimBase;
      if (total > _trimReported && !_trimmed.isClosed) {
        _trimReported = total;
        _trimmed.add(total);
      }
    } on Object {
      // Counters are statistics only.
    }
  }

  /// Starts a new trimmed count for the source about to load.
  Future<void> _resetTrimmed() async {
    final android = _android;
    if (android == null) return;
    final generation = ++_loadGeneration;
    _trimReported = Duration.zero;
    _baselineReady = false;
    Duration base;
    try {
      base = await android.skippedSilence();
    } on Object {
      base = Duration.zero;
    }
    // A later load owns the baseline now.
    if (generation != _loadGeneration) return;
    _trimBase = base;
    _baselineReady = true;
  }

  static EngineStatus _status(PlayerState s) {
    final completed = s.processingState == ProcessingState.completed;
    return EngineStatus(
      playing: s.playing && !completed,
      completed: completed,
      loading:
          s.processingState == ProcessingState.loading ||
          s.processingState == ProcessingState.buffering,
    );
  }

  /// Without Android effects this is a plain map. With them, silence removed
  /// up to a stop is reported before the status that stops.
  @override
  Stream<EngineStatus> get statuses => _mergeRefusals(
    _android == null
        ? _audio.playerStateStream.map(_status)
        : _audio.playerStateStream.asyncMap((s) async {
            if (!s.playing || s.processingState == ProcessingState.completed) {
              await _pollTrimmed();
            }
            return _status(s);
          }),
  );

  // A play the session refused: the status goes back to not playing, as
  // just_audio does when its own activation fails.
  final _refused = StreamController<EngineStatus>.broadcast(sync: true);

  Stream<EngineStatus> _mergeRefusals(Stream<EngineStatus> statuses) {
    if (activateSession == null) return statuses;
    late StreamController<EngineStatus> out;
    final subs = <StreamSubscription<EngineStatus>>[];
    out = StreamController<EngineStatus>(
      sync: true,
      onListen: () {
        subs
          ..add(statuses.listen(out.add, onError: out.addError))
          ..add(_refused.stream.listen(out.add));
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

  /// With trimming on, the removed time is read before each position goes
  /// out, so it is reported no later than the position that includes it.
  @override
  Stream<Duration> get positions => _android == null
      ? _audio.positionStream
      : _audio.positionStream.asyncMap((p) async {
          await _pollTrimmed();
          return p;
        });

  @override
  Stream<Duration> get bufferedPositions => _audio.bufferedPositionStream;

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
  Stream<Duration> get trimmed =>
      _android == null ? const Stream.empty() : _trimmed.stream;

  @override
  Future<Duration?> loadFile(String path, {Duration? start}) {
    _halts++;
    _live = false;
    if (_android == null) {
      return _audio.setFilePath(path, initialPosition: start);
    }
    final stops = _stops;
    return _prepareLoad().then((_) {
      _abandonIfStopped(stops);
      return _audio.setFilePath(path, initialPosition: start);
    });
  }

  @override
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  }) {
    _halts++;
    _live = false;
    if (_android == null) {
      return _audio.setUrl(url, headers: headers, initialPosition: start);
    }
    final stops = _stops;
    return _prepareLoad().then((_) {
      _abandonIfStopped(stops);
      return _audio.setUrl(url, headers: headers, initialPosition: start);
    });
  }

  @override
  Stream<String?> get icyTitles =>
      _audio.icyMetadataStream.map((metadata) => metadata?.info?.title);

  @override
  Future<void> loadLive(String url, {bool hls = false}) {
    Future<Duration?> load() => hls
        ? _audio.setAudioSource(HlsAudioSource(Uri.parse(url)))
        : _audio.setUrl(url);
    _halts++;
    _live = true;
    if (_android == null) return load();
    final stops = _stops;
    return _prepareLoad().then((_) async {
      _abandonIfStopped(stops);
      await load();
    });
  }

  // Bumped by every pause, stop, load and dispose: a play waiting for the
  // session activation that sees it changed is cancelled.
  var _halts = 0;

  // Bumped by every stop: a load still preparing when it happens is abandoned.
  var _stops = 0;

  void _abandonIfStopped(int stops) {
    if (stops != _stops) {
      throw PlayerInterruptedException('Loading interrupted');
    }
  }

  /// The effects in force are on the platform before the source loads.
  Future<void> _prepareLoad() async {
    await _applyEffects();
    await _resetTrimmed();
  }

  /// The session was refused to the play that started at [halts]: whatever
  /// just_audio believed, nothing plays, and the status says so. False when a
  /// pause, stop, load or dispose came during the cleanup itself: the attempt
  /// is stale then and publishes nothing.
  Future<bool> _refuse(int halts) async {
    await _audio.pause();
    if (halts != _halts) return false;
    if (!_refused.isClosed) _refused.add(const EngineStatus(playing: false));
    return true;
  }

  @override
  Future<void> play() async {
    final activate = activateSession;
    if (activate != null) {
      final halts = _halts;
      bool active;
      try {
        active = await activate();
      } catch (_) {
        // iOS reports a refused activation as an exception. A cancelled
        // attempt's outcome, an exception too, matters no more.
        if (halts != _halts) return;
        if (!await _refuse(halts)) return;
        rethrow;
      }
      // A pause, stop, load or dispose that came while the session was being
      // activated cancels this play, and nothing it finds out matters any
      // more (a newer play may already be running).
      if (halts != _halts) return;
      if (!active) await _refuse(halts);
      if (!active) return;
    }
    await _audio.play();
  }

  @override
  Future<void> pause() {
    _halts++;
    return _audio.pause();
  }

  @override
  Future<void> stop() {
    _stops++;
    _halts++;
    return _audio.stop();
  }

  @override
  Future<void> seek(Duration position) => _audio.seek(position);

  @override
  Future<void> setSpeed(double speed) => _audio.setSpeed(speed);

  /// just_audio keeps the volume across sources and writes it again to a
  /// platform player it recreates.
  @override
  Future<void> setVolume(double volume) => _audio.setVolume(volume);

  @override
  Future<void> dispose() async {
    _disposed = true;
    _halts++;
    await _effectsSub?.cancel();
    await _trimmed.close();
    await _refused.close();
    await _audio.dispose();
  }
}
