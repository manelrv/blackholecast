/// The user's playback preferences: default speed, skip intervals, the
/// Up Next queue behavior and the download options.
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

import 'episode_list.dart';

/// Slowest and fastest playback speed.
const minSpeed = 0.5;
const maxSpeed = 3.0;

/// Speeds offered as shortcuts next to the slider.
const speedPresets = [0.8, 1.0, 1.2, 1.5, 2.0];

/// Seconds the "back" button can skip.
const skipBackOptions = [5, 10, 15, 30, 45, 60];

/// Seconds the "forward" button can skip.
const skipForwardOptions = [10, 15, 30, 45, 60, 90];

/// Seconds the volume fades out before the sleep timer pauses playback; 0 is
/// off (it pauses at once).
const sleepFadeOptions = [0, 10, 30, 60];

/// The sleep timer fades out over 30 s unless the user changes it.
const defaultSleepFadeSeconds = 30;

const defaultSpeed = 1.0;
const defaultSkipBack = 15;
const defaultSkipForward = 30;

/// What the headset, car and AirPods next/previous buttons do (S7).
enum HeadsetButtonsMode {
  /// Next skips forward and previous skips back by the configured seconds.
  skip,

  /// Next plays the next queued episode (nothing if the queue is empty);
  /// previous restarts the current episode.
  episode,
}

const defaultAutoplayQueue = true;

/// With the queue empty, the next unplayed episode of the podcast plays (D9).
const defaultContinueWithPodcast = true;
const defaultHeadsetButtons = HeadsetButtonsMode.skip;

/// Downloads use Wi-Fi only unless the user allows mobile data (S5).
const defaultAllowMobileData = false;

/// No new-episode notifications until the user turns them on (S9).
const defaultNotifyNewEpisodes = false;

/// A download is deleted once its episode is played, unless the user turns
/// this off (S12).
const defaultDeleteAfterListening = true;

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
    this.autoplayQueue = defaultAutoplayQueue,
    this.continueWithPodcast = defaultContinueWithPodcast,
    this.headsetButtons = defaultHeadsetButtons,
    this.allowMobileData = defaultAllowMobileData,
    this.notifyNewEpisodes = defaultNotifyNewEpisodes,
    this.deleteAfterListening = defaultDeleteAfterListening,
    this.defaultEpisodeSort = EpisodeSort.newest,
    this.sleepFadeSeconds = defaultSleepFadeSeconds,
  });

  /// Speed applied to every episode, `0.5..3.0` in 0.1 steps.
  final double speed;

  /// Seconds the back button rewinds; one of [skipBackOptions].
  final int skipBack;

  /// Seconds the forward button skips; one of [skipForwardOptions].
  final int skipForward;

  /// Whether the next queued episode starts when the current one ends.
  final bool autoplayQueue;

  /// Whether, with autoplay on and the queue empty, the next unplayed episode
  /// of the finished episode's podcast starts when it ends (D9).
  final bool continueWithPodcast;

  /// What the headset next/previous buttons do.
  final HeadsetButtonsMode headsetButtons;

  /// Whether downloads may use mobile data; otherwise they wait for Wi-Fi.
  final bool allowMobileData;

  /// Whether the background refresh posts a notification for new episodes.
  final bool notifyNewEpisodes;

  /// Whether an episode's download is deleted once it is played (S12).
  final bool deleteAfterListening;

  /// The episode order of every episodic podcast that has none of its own
  /// (D45, synced); a serial podcast keeps its listening order.
  final EpisodeSort defaultEpisodeSort;

  /// Seconds the sleep timer fades the volume out before it pauses; one of
  /// [sleepFadeOptions], 0 = off. Device-local.
  final int sleepFadeSeconds;

  Duration get skipBackDuration => Duration(seconds: skipBack);
  Duration get skipForwardDuration => Duration(seconds: skipForward);

  PlaybackSettings copyWith({
    double? speed,
    int? skipBack,
    int? skipForward,
    bool? autoplayQueue,
    bool? continueWithPodcast,
    HeadsetButtonsMode? headsetButtons,
    bool? allowMobileData,
    bool? notifyNewEpisodes,
    bool? deleteAfterListening,
    EpisodeSort? defaultEpisodeSort,
    int? sleepFadeSeconds,
  }) => PlaybackSettings(
    speed: speed ?? this.speed,
    skipBack: skipBack ?? this.skipBack,
    skipForward: skipForward ?? this.skipForward,
    autoplayQueue: autoplayQueue ?? this.autoplayQueue,
    continueWithPodcast: continueWithPodcast ?? this.continueWithPodcast,
    headsetButtons: headsetButtons ?? this.headsetButtons,
    allowMobileData: allowMobileData ?? this.allowMobileData,
    notifyNewEpisodes: notifyNewEpisodes ?? this.notifyNewEpisodes,
    deleteAfterListening: deleteAfterListening ?? this.deleteAfterListening,
    defaultEpisodeSort: defaultEpisodeSort ?? this.defaultEpisodeSort,
    sleepFadeSeconds: sleepFadeSeconds ?? this.sleepFadeSeconds,
  );

  @override
  bool operator ==(Object other) =>
      other is PlaybackSettings &&
      other.speed == speed &&
      other.skipBack == skipBack &&
      other.skipForward == skipForward &&
      other.autoplayQueue == autoplayQueue &&
      other.continueWithPodcast == continueWithPodcast &&
      other.headsetButtons == headsetButtons &&
      other.allowMobileData == allowMobileData &&
      other.notifyNewEpisodes == notifyNewEpisodes &&
      other.deleteAfterListening == deleteAfterListening &&
      other.defaultEpisodeSort == defaultEpisodeSort &&
      other.sleepFadeSeconds == sleepFadeSeconds;

  @override
  int get hashCode => Object.hash(
    speed,
    skipBack,
    skipForward,
    autoplayQueue,
    continueWithPodcast,
    headsetButtons,
    allowMobileData,
    notifyNewEpisodes,
    deleteAfterListening,
    defaultEpisodeSort,
    sleepFadeSeconds,
  );

  @override
  String toString() =>
      'PlaybackSettings(speed: $speed, skipBack: $skipBack, '
      'skipForward: $skipForward, autoplayQueue: $autoplayQueue, '
      'continueWithPodcast: $continueWithPodcast, '
      'headsetButtons: ${headsetButtons.name}, '
      'allowMobileData: $allowMobileData, '
      'notifyNewEpisodes: $notifyNewEpisodes, '
      'deleteAfterListening: $deleteAfterListening, '
      'defaultEpisodeSort: ${defaultEpisodeSort.name}, '
      'sleepFadeSeconds: $sleepFadeSeconds)';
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

  /// Stores whether the queue plays on automatically.
  Future<void> setAutoplayQueue(bool autoplay);

  /// Stores whether an empty queue continues with the podcast (D9).
  Future<void> setContinueWithPodcast(bool value);

  /// Stores what the headset next/previous buttons do.
  Future<void> setHeadsetButtons(HeadsetButtonsMode mode);

  /// Stores whether downloads may use mobile data (S5).
  Future<void> setAllowMobileData(bool allow);

  /// Stores whether the background refresh notifies about new episodes (S9).
  Future<void> setNotifyNewEpisodes(bool notify);

  /// Stores whether a download is deleted once its episode is played (S12).
  Future<void> setDeleteAfterListening(bool delete);

  /// Stores the default episode order (D45, synced).
  Future<void> setDefaultEpisodeSort(EpisodeSort sort);

  /// Stores the sleep timer's fade-out length in seconds, device-local.
  /// Throws [ArgumentError] when [seconds] is not in [sleepFadeOptions].
  Future<void> setSleepFadeSeconds(int seconds);
}
