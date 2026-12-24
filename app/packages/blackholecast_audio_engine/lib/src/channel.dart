import 'dart:async';

import 'messages.g.dart';

/// Something the native engine reported.
sealed class AudioEngineEvent {
  const AudioEngineEvent();
}

class StateEvent extends AudioEngineEvent {
  const StateEvent(this.state);
  final EngineState state;
}

/// Source position.
class PositionEvent extends AudioEngineEvent {
  const PositionEvent(this.position);
  final Duration position;
}

/// Source duration.
class DurationEvent extends AudioEngineEvent {
  const DurationEvent(this.duration);
  final Duration duration;
}

/// Source time removed by trimming since the last load; cumulative.
class TrimmedEvent extends AudioEngineEvent {
  const TrimmedEvent(this.trimmed);
  final Duration trimmed;
}

class ErrorEvent extends AudioEngineEvent {
  const ErrorEvent(this.code, this.message);
  final String code;
  final String message;
}

/// The native engine as Dart sees it: commands and one event stream. All
/// times are source time. A failing command throws a `PlatformException`
/// whose code is the engine error code (`file_open_failed`, `no_source`, ...).
abstract interface class AudioEngineChannel {
  Stream<AudioEngineEvent> get events;

  /// Loads the local file; completes when ready, with the duration if known.
  Future<Duration?> load(String localPath, Duration start);

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setSpeed(double speed);
  Future<void> setTrimLevel(EngineTrimLevel level);
  Future<void> setBoost(bool enabled);

  /// Output volume, 0.0 to 1.0; stays in force across loads.
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

/// [AudioEngineChannel] over the Pigeon channels. There is one native engine
/// per app: create a single instance. Creating it registers the event
/// handler, so build it only where the engine is used.
class PigeonAudioEngineChannel implements AudioEngineChannel {
  PigeonAudioEngineChannel({AudioEngineHostApi? host})
    : _host = host ?? AudioEngineHostApi() {
    AudioEngineEvents.setUp(_Events(_events));
  }

  final AudioEngineHostApi _host;

  /// Numbers this channel's commands: the platform starts each call in its
  /// own task, so native applies them in this order, not in arrival order.
  /// The session is later than any earlier channel's (a restarted Dart side
  /// starts the numbering over).
  final _session = _nextSession();
  var _seq = 0;

  static var _lastSession = 0;
  static int _nextSession() {
    final now = DateTime.now().microsecondsSinceEpoch;
    return _lastSession = now > _lastSession ? now : _lastSession + 1;
  }

  final _events = StreamController<AudioEngineEvent>.broadcast(sync: true);

  @override
  Stream<AudioEngineEvent> get events => _events.stream;

  @override
  Future<Duration?> load(String localPath, Duration start) async {
    final ms = await _host.load(
      _session,
      _seq++,
      localPath,
      start.inMilliseconds,
    );
    return ms == null ? null : Duration(milliseconds: ms);
  }

  @override
  Future<void> play() => _host.play(_session, _seq++);

  @override
  Future<void> pause() => _host.pause(_session, _seq++);

  @override
  Future<void> seek(Duration position) =>
      _host.seek(_session, _seq++, position.inMilliseconds);

  @override
  Future<void> setSpeed(double speed) =>
      _host.setSpeed(_session, _seq++, speed);

  @override
  Future<void> setTrimLevel(EngineTrimLevel level) =>
      _host.setTrimLevel(_session, _seq++, level);

  @override
  Future<void> setBoost(bool enabled) =>
      _host.setBoost(_session, _seq++, enabled);

  @override
  Future<void> setVolume(double volume) =>
      _host.setVolume(_session, _seq++, volume);

  @override
  Future<void> dispose() async {
    try {
      await _host.dispose(_session, _seq++);
    } finally {
      // The handler and the stream go whatever the native side did.
      AudioEngineEvents.setUp(null);
      await _events.close();
    }
  }
}

class _Events implements AudioEngineEvents {
  _Events(this._out);
  final StreamController<AudioEngineEvent> _out;

  void _add(AudioEngineEvent e) {
    if (!_out.isClosed) _out.add(e);
  }

  @override
  void onState(EngineState state) => _add(StateEvent(state));

  @override
  void onPositionMs(int positionMs) =>
      _add(PositionEvent(Duration(milliseconds: positionMs)));

  @override
  void onDurationMs(int durationMs) =>
      _add(DurationEvent(Duration(milliseconds: durationMs)));

  @override
  void onTrimmedMs(int trimmedMs) =>
      _add(TrimmedEvent(Duration(milliseconds: trimmedMs)));

  @override
  void onError(String code, String message) => _add(ErrorEvent(code, message));
}
