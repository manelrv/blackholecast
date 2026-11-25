import 'dart:async';
import 'dart:developer' as developer;

import 'package:just_audio/just_audio.dart';

import '../../domain/playback_effects.dart';
import 'android_effects.dart';
import 'playback_engine.dart';

/// [PlaybackEngine] over just_audio; source time is the platform's own.
///
/// With [android] and [effects] (Android only) the effects in force are
/// applied to the player and follow the source live: voice boost and silence
/// trimming (see `android_effects.dart`). A change of trim level reaches the
/// episode that is playing with a flush of the audio pipeline (a seek to the
/// same position, no reload). The time ExoPlayer removes is reported as
/// [trimmed].
class JustAudioEngine implements PlaybackEngine {
  JustAudioEngine({
    AudioPlayer? audio,
    AndroidEffects? android,
    PlaybackEffectsSource? effects,
  }) : assert(
         (android == null) == (effects == null),
         'android and effects go together',
       ),
       _audio = audio ?? AudioPlayer(),
       _android = android,
       _effects = effects {
    if (android != null) {
      unawaited(_applyEffects());
      _effectsSub = effects!.changes.listen((_) => _applyEffects());
    }
  }

  final AudioPlayer _audio;
  final AndroidEffects? _android;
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
  var _trimActive = false;
  var _disposed = false;

  /// Applies the effects in force; calls queue up, so the last one wins.
  Future<void> _applyEffects() {
    final android = _android;
    if (android == null) return Future.value();
    return _applying = _applying.then((_) async {
      if (_disposed) return;
      final wanted = _effects!.current;
      final params = SkipSilenceParameters.forLevel(wanted.trim);
      try {
        if (_boostApplied != wanted.boost) {
          await android.setBoost(wanted.boost);
          _boostApplied = wanted.boost;
        }
        final skip = params != null;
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
        // New parameters reach the loaded source at the next pipeline flush.
        if (flush) await android.flushPipeline();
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
    final android = _android;
    if (android == null || !_trimActive || _disposed) return;
    try {
      final total = await android.skippedSilence() - _trimBase;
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
    _trimReported = Duration.zero;
    if (android == null) return;
    try {
      _trimBase = await android.skippedSilence();
    } on Object {
      _trimBase = Duration.zero;
    }
  }

  @override
  Stream<EngineStatus> get statuses => _audio.playerStateStream.asyncMap((
    s,
  ) async {
    final completed = s.processingState == ProcessingState.completed;
    // Silence removed up to a stop is reported before the status that stops.
    if (!s.playing || completed) await _pollTrimmed();
    return EngineStatus(
      playing: s.playing && !completed,
      completed: completed,
      loading:
          s.processingState == ProcessingState.loading ||
          s.processingState == ProcessingState.buffering,
    );
  });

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
  Stream<Duration> get trimmed => _trimmed.stream;

  @override
  Future<Duration?> loadFile(String path, {Duration? start}) async {
    await _prepareLoad();
    return _audio.setFilePath(path, initialPosition: start);
  }

  @override
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  }) async {
    await _prepareLoad();
    return _audio.setUrl(url, headers: headers, initialPosition: start);
  }

  /// The effects in force are on the platform before the source loads.
  Future<void> _prepareLoad() async {
    if (_android == null) return;
    await _applyEffects();
    await _resetTrimmed();
  }

  @override
  Future<void> play() => _audio.play();

  @override
  Future<void> pause() => _audio.pause();

  @override
  Future<void> seek(Duration position) => _audio.seek(position);

  @override
  Future<void> setSpeed(double speed) => _audio.setSpeed(speed);

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _effectsSub?.cancel();
    await _trimmed.close();
    await _audio.dispose();
  }
}
