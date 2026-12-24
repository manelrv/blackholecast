/// Sleep timer: pauses playback after a while or at the end of the episode.
///
/// Pure Dart; time is injectable so tests can run on fake time.
library;

import 'dart:async';

import 'episode_player.dart';
import 'playback_settings.dart';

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

/// How often the volume steps down while the timer fades out.
const sleepFadeStep = Duration(milliseconds: 250);

/// Pauses an [EpisodePlayer] when the timer ends.
///
/// When it fires it pauses, calls `flush` (saves the listening position) and
/// clears itself. A countdown runs on [now] and a one-second ticker; the end
/// of episode variant fires when the player reports the episode completed and
/// is cleared as soon as a different episode loads. Nothing is persisted: a
/// new instance starts [SleepTimerOff].
///
/// **Fade out.** With [settings] and a `sleepFadeSeconds` above 0 (read live,
/// default 30), the volume of the player falls linearly to silence over the
/// last seconds before the timer pauses (a countdown: before its deadline;
/// end of episode: before the end of the media, at the playback speed; a
/// station fades like an episode in a countdown) and goes back to 100 % right
/// after the pause, so the next play is at full volume. The steps are
/// [sleepFadeStep] apart and only run while something plays. Any action that
/// keeps listening during the fade (pause, seek, another item, a new or
/// cancelled timer) puts the volume back at once and the fade does not come
/// back for that timer (an end of episode timer fades again after a seek out
/// of the last seconds); a countdown then still pauses at its deadline, at
/// once. Without [settings] there is no fade and nothing touches the volume.
class SleepTimer {
  SleepTimer(
    this._player, {
    required this._flush,
    DateTime Function()? now,
    PlaybackSettingsRepository? settings,
  }) : _now = now ?? DateTime.now {
    _sub = _player.states.listen(_onPlayer);
    _settingsSub = settings?.watch().listen(
      (s) => _fadeSeconds = s.sleepFadeSeconds,
      onError: (Object _) {},
    );
  }

  final EpisodePlayer _player;
  final Future<void> Function() _flush;
  final DateTime Function() _now;
  late final StreamSubscription<PlaybackState> _sub;
  late final StreamSubscription<PlaybackSettings>? _settingsSub;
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

  // Fade out.
  /// Off until the settings report (and always without a settings source).
  var _fadeSeconds = 0;
  Timer? _fadeArm;
  Timer? _fadeTicker;

  /// The volume was lowered and is not back yet; with the load and seek count
  /// it was lowered on, to tell an action of the listener.
  var _fading = false;
  var _fadeLoadId = 0;
  var _fadeSeekCount = 0;
  var _fadeResumeCount = 0;

  /// A listener's action cancelled the fade of this timer.
  var _fadeCancelled = false;

  /// The volume last sent (1.0 is the player's own).
  var _volume = 1.0;

  /// End of episode: the listening time left when the timer was set, when it
  /// was less than the fade (so the volume starts at 100 % and falls over what
  /// remains), and the seek count last seen (a seek voids it).
  Duration? _endSpan;
  var _endSeekCount = 0;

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
    _fadeArm?.cancel();
    _fadeTicker?.cancel();
    _fireTimer = null;
    _ticker = null;
    _fadeArm = null;
    _fadeTicker = null;
    _deadline = null;
    _target = null;
  }

  /// Pauses after [duration], replacing any timer that is set.
  void start(Duration duration) {
    if (_disposed) return;
    _stopTimers();
    _resetFade();
    if (duration <= Duration.zero) {
      _set(const SleepTimerOff());
      return;
    }
    final deadline = _now().add(duration);
    _deadline = deadline;
    _fireTimer = Timer(duration, _fire);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    // The fade can start at most this long before the deadline: from then on
    // the steps run (they read the length live, so a change applies).
    const longest = Duration(seconds: 60);
    if (duration > longest) {
      _fadeArm = Timer(duration - longest, _startFadeSteps);
    } else {
      _startFadeSteps();
    }
    _set(SleepTimerCountdown(duration));
  }

  /// Pauses when the loaded episode completes, replacing any timer.
  void startAtEndOfEpisode() {
    if (_disposed) return;
    _stopTimers();
    _resetFade();
    final now = _player.state;
    final episode = now.episode;
    _target = (now.podcast?.feedUrl, episode?.guid);
    _endSeekCount = now.seekCount;
    final left = _endLeft(now);
    final fade = Duration(seconds: _fadeSeconds);
    _endSpan = left != null && left < fade ? left : null;
    _set(const SleepTimerEndOfEpisode());
  }

  /// Clears the timer without pausing.
  void cancel() {
    _stopTimers();
    _resetFade();
    _set(const SleepTimerOff());
  }

  /// Back to a fresh timer: a fade in progress is undone (volume to 100 %).
  void _resetFade() {
    _fadeCancelled = false;
    _endSpan = null;
    _restoreVolume();
  }

  /// Puts the volume back at 100 % if the fade lowered it.
  void _restoreVolume() {
    final wasFading = _fading;
    _fading = false;
    if (wasFading || _volume != 1.0) _sendVolume(1.0);
  }

  void _sendVolume(double volume) {
    _volume = volume;
    // A failing volume write never breaks playback: the player drops it.
    unawaited(_player.setVolume(volume).catchError((Object _) {}));
  }

  /// Lowers the volume to [volume] (below 1) while something plays.
  void _fadeTo(double volume) {
    final s = _player.state;
    if (!_fading) {
      if (!s.playing) return;
      _fading = true;
      _fadeLoadId = s.loadId;
      _fadeSeekCount = s.seekCount;
      _fadeResumeCount = s.resumeCount;
    }
    final next = volume.clamp(0.0, 1.0);
    if (next != _volume) _sendVolume(next);
  }

  void _startFadeSteps() {
    _fadeTicker = Timer.periodic(sleepFadeStep, (_) => _fadeStep());
    _fadeStep();
  }

  /// A countdown's step: the volume follows the time left.
  void _fadeStep() {
    final deadline = _deadline;
    if (deadline == null || _fadeCancelled) return;
    final fade = Duration(seconds: _fadeSeconds);
    if (fade <= Duration.zero) {
      if (_fading) _restoreVolume();
      return;
    }
    final left = deadline.difference(_now());
    if (left >= fade && !_fading) return;
    _fadeTo(left.inMicroseconds / fade.inMicroseconds);
  }

  /// The listening time left in the loaded episode, null when there is no
  /// end (a station, an unknown duration).
  static Duration? _endLeft(PlaybackState s) {
    // The episode counts as finished at the outro point when the podcast
    // skips its outro (D16): that is where it completes.
    final duration = s.finishAt ?? s.duration;
    if (s.station != null || duration == null) return null;
    final media = duration - s.position;
    if (media < Duration.zero) return Duration.zero;
    final speed = s.speed > 0 ? s.speed : 1.0;
    return Duration(microseconds: (media.inMicroseconds / speed).round());
  }

  /// An action of the listener while the volume is lowered ends the fade of
  /// this timer: the volume is back at 100 % at once.
  void _watchListener(PlaybackState s) {
    if (!_fading) return;
    if (s.loadId != _fadeLoadId ||
        s.seekCount != _fadeSeekCount ||
        s.resumeCount != _fadeResumeCount ||
        !s.playing) {
      _fadeCancelled = true;
      _restoreVolume();
    }
  }

  /// End of episode: the volume follows the time left in the episode.
  void _endFade(PlaybackState s) {
    if (s.seekCount != _endSeekCount) {
      _endSeekCount = s.seekCount;
      _endSpan = null;
    }
    final fade = Duration(seconds: _fadeSeconds);
    if (fade <= Duration.zero) {
      if (_fading) _restoreVolume();
      return;
    }
    final left = _endLeft(s);
    if (left == null || left > fade) {
      // Outside the last seconds: a fade cancelled by a seek can come back.
      if (left != null) _fadeCancelled = false;
      return;
    }
    if (_fadeCancelled || !s.playing) return;
    final span = _endSpan != null && _endSpan! < fade ? _endSpan! : fade;
    _fadeTo(left.inMicroseconds / span.inMicroseconds);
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
    // The end of an episode is not an action of the listener.
    if (!(target != null && s.completed)) _watchListener(s);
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
    } else {
      _endFade(s);
    }
  }

  Future<void> _fire() async {
    _stopTimers();
    // The fade is over: what the pause does to the state is not an action of
    // the listener.
    final faded = _fading;
    _fading = false;
    _set(const SleepTimerOff());
    var paused = true;
    try {
      await _player.pause();
    } catch (_) {
      // The timer is already cleared; a failing pause shows as a player error.
      paused = false;
    }
    // Right after the pause (never after the flush, which can take long: a
    // play meanwhile must be at 100 %), so the pause is not heard at full
    // volume for a moment.
    if (faded) _sendVolume(1.0);
    if (!paused) return;
    try {
      await _flush();
    } catch (_) {
      // The timer is already cleared; saving the position is best effort.
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _stopTimers();
    // A fade cut short by closing the app part way never leaves it quiet.
    if (_fading) {
      _fading = false;
      try {
        await _player.setVolume(1.0);
      } catch (_) {}
    }
    await _settingsSub?.cancel();
    await _sub.cancel();
    await _changes.close();
  }
}
