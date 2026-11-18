/// The user's playback preferences: default speed and skip intervals.
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

/// Slowest and fastest playback speed.
const minSpeed = 0.5;
const maxSpeed = 3.0;

/// Speeds offered as shortcuts next to the slider.
const speedPresets = [0.8, 1.0, 1.2, 1.5, 2.0];

/// Seconds the "back" button can skip.
const skipBackOptions = [5, 10, 15, 30, 45, 60];

/// Seconds the "forward" button can skip.
const skipForwardOptions = [10, 15, 30, 45, 60, 90];

const defaultSpeed = 1.0;
const defaultSkipBack = 15;
const defaultSkipForward = 30;

/// [speed] kept within [minSpeed]..[maxSpeed] and rounded to a 0.1 step.
/// Not a number gives [defaultSpeed].
double normalizeSpeed(double speed) {
  if (speed.isNaN) return defaultSpeed;
  final tenths = (speed.clamp(minSpeed, maxSpeed) * 10).round();
  return tenths / 10;
}

/// Immutable playback preferences; the defaults apply until the user changes
/// them.
class PlaybackSettings {
  const PlaybackSettings({
    this.speed = defaultSpeed,
    this.skipBack = defaultSkipBack,
    this.skipForward = defaultSkipForward,
  });

  /// Speed applied to every episode, `0.5..3.0` in 0.1 steps.
  final double speed;

  /// Seconds the back button rewinds; one of [skipBackOptions].
  final int skipBack;

  /// Seconds the forward button skips; one of [skipForwardOptions].
  final int skipForward;

  Duration get skipBackDuration => Duration(seconds: skipBack);
  Duration get skipForwardDuration => Duration(seconds: skipForward);

  PlaybackSettings copyWith({double? speed, int? skipBack, int? skipForward}) =>
      PlaybackSettings(
        speed: speed ?? this.speed,
        skipBack: skipBack ?? this.skipBack,
        skipForward: skipForward ?? this.skipForward,
      );

  @override
  bool operator ==(Object other) =>
      other is PlaybackSettings &&
      other.speed == speed &&
      other.skipBack == skipBack &&
      other.skipForward == skipForward;

  @override
  int get hashCode => Object.hash(speed, skipBack, skipForward);

  @override
  String toString() =>
      'PlaybackSettings(speed: $speed, skipBack: $skipBack, '
      'skipForward: $skipForward)';
}

abstract interface class PlaybackSettingsRepository {
  /// The current settings, then every change. Missing or invalid stored
  /// values read as their defaults.
  Stream<PlaybackSettings> watch();

  /// Stores the default speed, clamped and rounded by [normalizeSpeed].
  Future<void> setSpeed(double speed);

  /// Throws [ArgumentError] when [seconds] is not in [skipBackOptions].
  Future<void> setSkipBack(int seconds);

  /// Throws [ArgumentError] when [seconds] is not in [skipForwardOptions].
  Future<void> setSkipForward(int seconds);
}
