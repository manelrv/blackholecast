/// Per-podcast playback settings (product spec S10): a speed of its own, and
/// seconds to skip at the start and the end of every episode. Synced between
/// devices (S18).
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

import 'episode_list.dart';
import 'playback_effects.dart';
import 'playback_settings.dart';

/// Largest intro or outro, in seconds.
const maxSkipSeconds = 180;

/// Steps of the intro and outro selectors.
const skipSecondsStep = 5;

/// The seconds an intro or outro can be: 0 (off) to 180 in steps of 5.
final skipSecondsOptions = List<int>.unmodifiable([
  for (var s = 0; s <= maxSkipSeconds; s += skipSecondsStep) s,
]);

/// Whether [seconds] is one of [skipSecondsOptions].
bool isSkipSeconds(int seconds) =>
    seconds >= 0 && seconds <= maxSkipSeconds && seconds % skipSecondsStep == 0;

/// Whether new episodes of a podcast are transcribed automatically (D35, S7):
/// its own choice, which overrides the general setting. No choice (null) follows
/// the general setting.
enum AutoTranscribe {
  /// Always transcribe the new episodes of this podcast.
  always,

  /// Never transcribe them automatically.
  never,
}

/// The playback settings of one podcast. The defaults apply when nothing is
/// stored: the global speed and no intro or outro skipping.
class PodcastPlaybackSettings {
  const PodcastPlaybackSettings({
    this.speed,
    this.skipIntroSeconds = 0,
    this.skipOutroSeconds = 0,
    this.trimLevel,
    this.voiceBoost,
    this.skipSponsorChapters,
    this.autoTranscribe,
    this.episodeSort,
  });

  /// The podcast's own speed, `0.5..3.0` in 0.1 steps; null uses the global
  /// speed.
  final double? speed;

  /// Seconds skipped when an episode starts from the beginning; 0 is off.
  final int skipIntroSeconds;

  /// Seconds before the end of an episode from which it counts as finished;
  /// 0 is off.
  final int skipOutroSeconds;

  /// The podcast's own silence trimming; null follows the global setting.
  final TrimLevel? trimLevel;

  /// The podcast's own voice boost; null follows the global setting.
  final bool? voiceBoost;

  /// Whether the player jumps over chapters whose title is a sponsor or ad
  /// word (D23, S2); null is off.
  final bool? skipSponsorChapters;

  /// The podcast's own choice about automatic transcription of its new
  /// episodes (D35); null follows the general setting.
  final AutoTranscribe? autoTranscribe;

  /// The podcast's own episode order (D45); null follows the default order
  /// (the synced global default, or the listening order of a serial podcast).
  final EpisodeSort? episodeSort;

  /// [skipSponsorChapters] as a plain flag.
  bool get skipsSponsors => skipSponsorChapters ?? false;

  /// The effects to play with, given the global ones.
  PlaybackEffects effectiveEffects(PlaybackEffects global) => PlaybackEffects(
    trim: trimLevel ?? global.trim,
    boost: voiceBoost ?? global.boost,
  );

  /// The speed to play at, given the global one.
  double effectiveSpeed(double global) => speed ?? global;

  Duration get skipIntro => Duration(seconds: skipIntroSeconds);
  Duration get skipOutro => Duration(seconds: skipOutroSeconds);

  @override
  bool operator ==(Object other) =>
      other is PodcastPlaybackSettings &&
      other.speed == speed &&
      other.skipIntroSeconds == skipIntroSeconds &&
      other.skipOutroSeconds == skipOutroSeconds &&
      other.trimLevel == trimLevel &&
      other.voiceBoost == voiceBoost &&
      other.skipSponsorChapters == skipSponsorChapters &&
      other.autoTranscribe == autoTranscribe &&
      other.episodeSort == episodeSort;

  @override
  int get hashCode => Object.hash(
    speed,
    skipIntroSeconds,
    skipOutroSeconds,
    trimLevel,
    voiceBoost,
    skipSponsorChapters,
    autoTranscribe,
    episodeSort,
  );

  @override
  String toString() =>
      'PodcastPlaybackSettings(speed: $speed, '
      'skipIntroSeconds: $skipIntroSeconds, '
      'skipOutroSeconds: $skipOutroSeconds, '
      'trimLevel: $trimLevel, voiceBoost: $voiceBoost, '
      'skipSponsorChapters: $skipSponsorChapters, '
      'autoTranscribe: $autoTranscribe, episodeSort: $episodeSort)';
}

abstract interface class PodcastPlaybackSettingsRepository {
  /// The settings of the podcast with [feedUrl] (see `normalizeFeedUrl`): the
  /// defaults when nothing is stored; emits on listen and after every change.
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl);

  /// Sets the podcast's own speed, clamped and rounded by [normalizeSpeed];
  /// null goes back to the global speed.
  Future<void> setSpeed(Uri feedUrl, double? speed);

  /// Throws [ArgumentError], changing nothing, when [seconds] is not in
  /// [skipSecondsOptions].
  Future<void> setSkipIntro(Uri feedUrl, int seconds);

  /// Throws [ArgumentError], changing nothing, when [seconds] is not in
  /// [skipSecondsOptions].
  Future<void> setSkipOutro(Uri feedUrl, int seconds);

  /// Sets the podcast's own silence trimming; null follows the global one.
  Future<void> setTrimLevel(Uri feedUrl, TrimLevel? level);

  /// Sets the podcast's own voice boost; null follows the global one.
  Future<void> setVoiceBoost(Uri feedUrl, bool? enabled);

  /// Sets whether the podcast's sponsor chapters are skipped; null is off.
  Future<void> setSkipSponsorChapters(Uri feedUrl, bool? enabled);

  /// Sets whether the podcast's new episodes are transcribed automatically;
  /// null follows the general setting.
  Future<void> setAutoTranscribe(Uri feedUrl, AutoTranscribe? choice);

  /// Sets the podcast's own episode order; null follows the default order.
  Future<void> setEpisodeSort(Uri feedUrl, EpisodeSort? sort);
}
