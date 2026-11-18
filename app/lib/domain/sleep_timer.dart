/// Sleep timer: pauses playback after a while or at the end of the episode.
///
/// Pure Dart; time is injectable so tests can run on fake time.
library;

import 'dart:async';

import 'episode_player.dart';

/// Minutes offered by the sleep timer, besides "end of episode".
const sleepTimerMinutes = [5, 10, 15, 30, 45, 60];

/// What the sleep timer is doing.
sealed class SleepTimerState {
  const SleepTimerState();
}

/// No timer is set.
class SleepTimerOff extends SleepTimerState {
  const SleepTimerOff();

  @override
  bool operator ==(Object other) => other is SleepTimerOff;

  @override
  int get hashCode => (SleepTimerOff).hashCode;
}

/// Playback pauses when [remaining] runs out (whole seconds, at least 1).
class SleepTimerCountdown extends SleepTimerState {
  const SleepTimerCountdown(this.remaining);

  final Duration remaining;

  @override
  bool operator ==(Object other) =>
      other is SleepTimerCountdown && other.remaining == remaining;

  @override
  int get hashCode => remaining.hashCode;

  @override
  String toString() => 'SleepTimerCountdown($remaining)';
}

/// Playback pauses when the current episode completes.
class SleepTimerEndOfEpisode extends SleepTimerState {
  const SleepTimerEndOfEpisode();

  @override
  bool operator ==(Object other) => other is SleepTimerEndOfEpisode;

  @override
  int get hashCode => (SleepTimerEndOfEpisode).hashCode;
}

/// Pauses an [EpisodePlayer] when the timer ends.
///
/// When it fires it pauses, calls `flush` (saves the listening position) and
/// clears itself. A countdown runs on [now] and a one-second ticker; the end
/// of episode variant fires when the player reports the episode completed and
/// is cleared as soon as a different episode loads. Nothing is persisted: a
/// new instance starts [SleepTimerOff].
class SleepTimer {
  SleepTimer(this._player, {required this._flush, DateTime Function()? now})
    : _now = now ?? DateTime.now {
    _sub = _player.states.listen(_onPlayer);
  }

  final EpisodePlayer _player;
  final Future<void> Function() _flush;
  final DateTime Function() _now;
  late final StreamSubscription<PlaybackState> _sub;
  final _changes = StreamController<SleepTimerState>.broadcast();

  SleepTimerState _state = const SleepTimerOff();
  Timer? _fireTimer;
  Timer? _ticker;
  DateTime? _deadline;

  /// The episode an end-of-episode timer was set for.
  (Uri?, String?)? _target;
  var _disposed = false;

  /// The load (`PlaybackState.loadId`) whose completion fired an end of
  /// episode timer.
  int? _endFiredLoadId;

  SleepTimerState get state => _state;

  /// Whether an end of episode timer stopped playback when the load
  /// [loadId] completed. The timer clears itself when it fires, so this lets
  /// others (the queue) tell that the episode was meant to be the last, in
  /// whichever order they hear about the completion.
  bool firedAtEndOfEpisode(int loadId) => _endFiredLoadId == loadId;

  /// Every state change, after [state] is updated.
  Stream<SleepTimerState> get states => _changes.stream;

  void _set(SleepTimerState next) {
    if (_disposed || next == _state) return;
    _state = next;
    _changes.add(next);
  }

  void _stopTimers() {
    _fireTimer?.cancel();
    _ticker?.cancel();
    _fireTimer = null;
    _ticker = null;
    _deadline = null;
    _target = null;
  }

  /// Pauses after [duration], replacing any timer that is set.
  void start(Duration duration) {
    if (_disposed) return;
    _stopTimers();
    if (duration <= Duration.zero) {
      _set(const SleepTimerOff());
      return;
    }
    final deadline = _now().add(duration);
    _deadline = deadline;
    _fireTimer = Timer(duration, _fire);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _set(SleepTimerCountdown(duration));
  }

  /// Pauses when the loaded episode completes, replacing any timer.
  void startAtEndOfEpisode() {
    if (_disposed) return;
    _stopTimers();
    final episode = _player.state.episode;
    _target = (_player.state.podcast?.feedUrl, episode?.guid);
    _set(const SleepTimerEndOfEpisode());
  }

  /// Clears the timer without pausing.
  void cancel() {
    _stopTimers();
    _set(const SleepTimerOff());
  }

  void _tick() {
    final deadline = _deadline;
    if (deadline == null) return;
    final left = deadline.difference(_now());
    if (left <= Duration.zero) return;
    final seconds = (left.inMilliseconds / 1000).ceil();
    _set(SleepTimerCountdown(Duration(seconds: seconds)));
  }

  void _onPlayer(PlaybackState s) {
    final target = _target;
    if (target == null) return;
    final other =
        s.episode == null ||
        s.podcast?.feedUrl != target.$1 ||
        s.episode?.guid != target.$2;
    if (other) {
      // Another episode was played: the timer no longer applies.
      cancel();
    } else if (s.completed) {
      _endFiredLoadId = s.loadId;
      unawaited(_fire());
    }
  }

  Future<void> _fire() async {
    _stopTimers();
    _set(const SleepTimerOff());
    try {
      await _player.pause();
      await _flush();
    } catch (_) {
      // The timer is already cleared; a failing pause shows as a player error.
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _stopTimers();
    await _sub.cancel();
    await _changes.close();
  }
}
