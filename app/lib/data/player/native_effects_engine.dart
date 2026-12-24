import 'dart:async';

import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';

import '../../domain/playback_effects.dart';
import 'playback_engine.dart';

/// A failure the native engine reported (an `error` event).
class NativeEngineError implements Exception {
  const NativeEngineError(this.code, this.message);

  /// Engine error code, such as `read_failed`.
  final String code;
  final String message;

  @override
  String toString() => 'NativeEngineError($code): $message';
}

/// [PlaybackEngine] over the native effects engine (silence trimming, voice
/// boost), local files only.
///
/// It lives in the app, not in the plugin package: it implements the app's
/// [PlaybackEngine] and reads the app's [PlaybackEffectsSource], and a
/// package cannot depend on the app. The package stays a plain native
/// wrapper ([AudioEngineChannel]).
///
/// The seam has no configure call, so the effects are read from [effects]
/// every time a file is loaded; the router hands the episode over (a new
/// load) when they change. Positions, durations and trimmed time are source
/// time, as the engine reports them. The speed survives loads (the
/// [PlaybackEngine] contract): it is re-applied after every load.
class NativeEffectsEngine implements LiveEffectsEngine {
  @override
  bool get appliesEffects => true;

  NativeEffectsEngine({
    required this._channel,
    required this._effects,
    this.activateSession,
  }) {
    _sub = _channel.events.listen(_onEvent);
  }

  final AudioEngineChannel _channel;

  /// Activates the audio session before every play (the native engine never
  /// touches it); false when it cannot be, and nothing plays then.
  final Future<bool> Function()? activateSession;
  final PlaybackEffectsSource _effects;
  late final StreamSubscription<AudioEngineEvent> _sub;

  final _statuses = StreamController<EngineStatus>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _durations = StreamController<Duration?>.broadcast();
  final _errors = StreamController<Object>.broadcast();
  final _trimmed = StreamController<Duration>.broadcast();

  /// The engine was asked to play and has not stopped since.
  var _wantsPlay = false;
  var _speed = 1.0;
  var _disposed = false;

  /// Bumped by every pause, stop, load and dispose: a play waiting for the
  /// session activation that sees it changed is cancelled.
  var _halts = 0;

  /// Completes when playback stops; every pending [play] waits on it.
  Completer<void>? _stop;

  @override
  Stream<EngineStatus> get statuses => _statuses.stream;

  @override
  Stream<Duration> get positions => _positions.stream;

  /// Local files only: always fully available, nothing to report.
  @override
  Stream<Duration> get bufferedPositions => const Stream.empty();

  @override
  Stream<Duration?> get durations => _durations.stream;

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Stream<Duration> get trimmed => _trimmed.stream;

  /// Playback stopped (paused, completed, failed, replaced): drops the
  /// request to play and completes every pending [play].
  void _settlePlays() {
    _wantsPlay = false;
    final stop = _stop;
    _stop = null;
    if (stop != null && !stop.isCompleted) stop.complete();
  }

  void _onEvent(AudioEngineEvent event) {
    switch (event) {
      case StateEvent(:final state):
        switch (state) {
          case EngineState.loading:
            _statuses.add(EngineStatus(playing: _wantsPlay, loading: true));
          case EngineState.ready:
            _statuses.add(EngineStatus(playing: _wantsPlay));
          case EngineState.playing:
            _wantsPlay = true;
            _statuses.add(const EngineStatus(playing: true));
          case EngineState.paused:
            _settlePlays();
            _statuses.add(const EngineStatus(playing: false));
          case EngineState.completed:
            _settlePlays();
            _statuses.add(const EngineStatus(playing: false, completed: true));
          case EngineState.error:
            _settlePlays();
            _statuses.add(const EngineStatus(playing: false));
        }
      case PositionEvent(:final position):
        _positions.add(position);
      case DurationEvent(:final duration):
        _durations.add(duration);
      case TrimmedEvent(:final trimmed):
        _trimmed.add(trimmed);
      case ErrorEvent(:final code, :final message):
        _settlePlays();
        _errors.add(NativeEngineError(code, message));
    }
  }

  @override
  Future<void> applyEffects() async {
    final now = _effects.current;
    await _channel.setTrimLevel(EngineTrimLevel.values.byName(now.trim.name));
    await _channel.setBoost(now.boost);
  }

  @override
  Future<Duration?> loadFile(String path, {Duration? start}) async {
    _halts++;
    _settlePlays();
    await applyEffects();
    final duration = await _channel.load(path, start ?? Duration.zero);
    // The seam says a speed survives loads: enforced here whatever the native
    // side does with a new source.
    if (_speed != 1.0) await _channel.setSpeed(_speed);
    return duration;
  }

  /// Not supported: this engine plays local files only (streaming comes
  /// later). Callers must pick the other engine for a URL.
  @override
  Future<Duration?> loadUrl(
    String url, {
    Map<String, String>? headers,
    Duration? start,
  }) => Future.error(
    UnsupportedError('The effects engine plays local files only'),
  );

  /// The session was refused to the current play: it reports not playing, and
  /// a play that was already running ends too (as when the channel's own
  /// play fails).
  Future<void> _refuse() async {
    if (!_statuses.isClosed) _statuses.add(const EngineStatus(playing: false));
    final wasPlaying = _wantsPlay;
    _settlePlays();
    if (!wasPlaying) return;
    try {
      await _channel.pause();
    } catch (_) {
      // The refusal is what gets reported.
    }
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
        await _refuse();
        // A pause or play during the cleanup makes this refusal stale too.
        if (halts != _halts) return;
        rethrow;
      }
      // A pause, stop, load or dispose that came while the session was being
      // activated cancels this play, and nothing it finds out matters any
      // more (a newer play may already be running).
      if (halts != _halts) return;
      if (!active) {
        await _refuse();
        return;
      }
    }
    _wantsPlay = true;
    // A repeated play shares the pending completer: all of them finish when
    // playback stops.
    final stop = _stop ??= Completer<void>();
    try {
      await _channel.play();
    } catch (_) {
      _settlePlays();
      rethrow;
    }
    return stop.future;
  }

  @override
  Future<void> pause() {
    _halts++;
    _settlePlays();
    return _channel.pause();
  }

  /// Local files only: nothing loads over a network, so stopping is pausing.
  @override
  Future<void> stop() => pause();

  @override
  Future<void> seek(Duration position) => _channel.seek(position);

  @override
  Future<void> setSpeed(double speed) {
    _speed = speed;
    return _channel.setSpeed(speed);
  }

  /// The native mixer keeps the volume across loads; nothing to re-apply.
  @override
  Future<void> setVolume(double volume) => _channel.setVolume(volume);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _halts++;
    _settlePlays();
    try {
      await _channel.dispose();
    } finally {
      // Streams and the subscription close whatever the native side did.
      await _sub.cancel();
      await Future.wait([
        _statuses.close(),
        _positions.close(),
        _durations.close(),
        _errors.close(),
        _trimmed.close(),
      ]);
    }
  }
}
