/// Playback of one episode at a time.
///
/// Pure Dart: implementations (just_audio, fakes) live outside `domain/`.
library;

import 'chapter.dart';
import 'podcast.dart';
import 'radio_station.dart';

/// A sponsor chapter the player jumped over (D23, S2): the media time
/// [start] to [end] that was skipped. [serial] counts the jumps of the
/// player, so an observer shows each one once (a SnackBar with "Undo": seek
/// back to [start]).
///
/// [undoable] is false when the jump ended the episode (the sponsor chapter
/// ran to the end or into the outro): the queue goes on and there is nothing
/// to jump back within this load.
class SponsorSkip {
  const SponsorSkip({
    required this.start,
    required this.end,
    required this.serial,
    this.undoable = true,
  });

  final Duration start;
  final Duration end;
  final int serial;
  final bool undoable;

  @override
  bool operator ==(Object other) =>
      other is SponsorSkip &&
      other.start == start &&
      other.end == end &&
      other.serial == serial &&
      other.undoable == undoable;

  @override
  int get hashCode => Object.hash(start, end, serial, undoable);

  @override
  String toString() => 'SponsorSkip($start, $end, #$serial)';
}

/// How long a streamed episode may stay without audio after the play request
/// before the player stops and reports [AudioStartTimeout].
const audioStartTimeout = Duration(seconds: 30);

/// How long a streamed episode must report no loading before
/// [PlaybackState.stalled] clears.
const stallHold = Duration(seconds: 3);

/// [PlaybackState.error] when a streamed episode produced no audio within
/// [audioStartTimeout] of the play request (the audio server did not answer).
class AudioStartTimeout {
  const AudioStartTimeout();

  @override
  String toString() => 'AudioStartTimeout';
}

/// A streamed episode lost its connection after audio had started.
class AudioConnectionLost {
  const AudioConnectionLost();

  @override
  String toString() => 'AudioConnectionLost';
}

/// [PlaybackState.error] for a file of My files that cannot be played because
/// the automatic deletion is taking it right now (its pin was refused). Nothing
/// was looked up or loaded; Resume or a new play tries again.
class LocalFileUnavailable {
  const LocalFileUnavailable();

  @override
  String toString() => 'LocalFileUnavailable';
}

/// What the player is doing right now. Immutable; [idle] means nothing is
/// loaded.
class PlaybackState {
  const PlaybackState({
    this.podcast,
    this.episode,
    this.playing = false,
    this.loading = false,
    this.position = Duration.zero,
    this.duration,
    this.error,
    this.completed = false,
    this.seekCount = 0,
    this.loadId = 0,
    this.speed = 1.0,
    this.chapters = const [],
    this.skipped = Duration.zero,
    this.trimmed = Duration.zero,
    this.effectsUnavailable = false,
    this.effectsApplied = false,
    this.sponsorSkip,
    this.audioStarted = true,
    this.waitingForNetwork = false,
    this.streaming = false,
    this.stalled = false,
    this.station,
    this.liveTitle,
    this.resumeCount = 0,
    this.finishAt,
  });

  /// Nothing loaded.
  static const idle = PlaybackState();

  final Podcast? podcast;
  final Episode? episode;
  final bool playing;

  /// True while the media loads or rebuffers.
  final bool loading;
  final Duration position;

  /// Null while unknown.
  final Duration? duration;

  /// Set when loading or playing failed; null otherwise.
  final Object? error;

  /// True once the episode played to its end; reset by the next [play].
  final bool completed;

  /// How many times the user sought in the loaded episode; lets observers tell
  /// a jump from normal progress.
  final int seekCount;

  /// Identifies the [EpisodePlayer.play] call that produced this state, so
  /// observers can tell a reload of the same episode from rebuffering.
  final int loadId;

  /// Playback speed, `0.5..3.0`; 1.0 is normal.
  final double speed;

  /// The chapters of the loaded episode, ordered by start; empty while they
  /// are being found, and when the episode has none (S8).
  final List<Chapter> chapters;

  /// Media time the per-podcast intro and outro skip (S10, D16) passed over
  /// in this load: the intro when it was skipped, the rest of the episode
  /// when the outro was reached. Only grows within a load ([loadId]); the
  /// statistics (S3) count its increases.
  final Duration skipped;

  /// Source time that silence trimming removed in this load (listen-better,
  /// S2): `position` and `duration` are source time, so while trimming the
  /// position advances by more than was played; the played time is that
  /// advance minus the increase of this. Only grows within a load
  /// ([loadId]), also across a hand-over between engines. The statistics
  /// count its increases as time saved by trimming.
  final Duration trimmed;

  /// True when the effects engine (silence trimming, voice boost) could not
  /// play this episode and the standard engine took over, so the effects are
  /// not applied: its file was gone or could not be opened. Set for the rest
  /// of the load (a hand-over keeps it); the next load starts clear. A later
  /// UI can show it; the player does not retry the effects engine for the
  /// episode.
  final bool effectsUnavailable;

  /// True when the source playing now goes through an engine that applies
  /// the effects (silence trimming, voice boost): the effects engine on iOS
  /// (downloaded episodes only), the standard engine on Android. A streamed
  /// episode on iOS is false whatever the downloads say. Follows hand-overs
  /// and fallbacks; the player indicator shows only while this is true.
  final bool effectsApplied;

  /// The latest sponsor chapter skipped in this load; null when none was. A
  /// new jump has a new [SponsorSkip.serial].
  final SponsorSkip? sponsorSkip;

  /// False while a streamed load waits for its audio to really start (I28):
  /// the engine may report ready, playing and a moving position without any
  /// data, so the position is not progress. Nothing is saved, counted or
  /// recorded from such a load. Always true for local files, and for a
  /// streamed load once data arrived; a load whose start timed out stays
  /// false until it is loaded again.
  final bool audioStarted;

  /// A lost stream is waiting for the network or reloading automatically.
  /// The media session stays buffering until the reload starts playing.
  final bool waitingForNetwork;

  /// The current source is a stream rather than a downloaded file.
  final bool streaming;

  /// A streamed, playing episode is waiting for data: true from the first
  /// [loading] report and until it has reported none for [stallHold]. Holds
  /// through engines that flap [loading] on and off while offline (iOS).
  /// While it is true and the device is offline the [position] stays where
  /// the stall began.
  final bool stalled;

  /// The live radio station playing now; null for an episode. A station is a
  /// live item (D52): [podcast] and [episode] hold its name and logo (see
  /// `liveItemOf`) so what shows the loaded item works unchanged, but it has
  /// no duration, no seek, no saved position, history or statistics, no
  /// chapters and no queue advance, and it never completes: a stream that
  /// ends is reconnected. [position] stays at zero.
  final RadioStation? station;

  /// What the station says is playing (the ICY `StreamTitle`), trimmed; null
  /// while it sends none. Only for a station.
  final String? liveTitle;

  /// How many times [EpisodePlayer.resume] was called in this load (even when
  /// the player was already playing), so observers can tell the listener
  /// pressed play. Not part of [sameStructure]: nothing shows it.
  final int resumeCount;

  /// The position from which the episode counts as finished when the podcast's
  /// outro skip applies (the duration minus the outro, D16), null otherwise
  /// (the end is then the [duration]). Not part of [sameStructure].
  final Duration? finishAt;

  /// The loaded item is a live radio station.
  bool get live => station != null;

  /// Index in [chapters] of the chapter playing now; -1 without chapters or
  /// before the first one.
  int get chapterIndex => chapterIndexAt(chapters, position);

  /// The chapter playing at [position]; null without chapters or before the
  /// first one.
  Chapter? get chapter {
    final index = chapterIndex;
    return index < 0 ? null : chapters[index];
  }

  /// This state with the fields that move on their own while playing
  /// ([position] and the growing [skipped] and [trimmed]) cleared, so two
  /// states that differ only in progress compare equal through
  /// [sameStructure].
  PlaybackState withoutProgress() => copyWith(
    position: Duration.zero,
    skipped: Duration.zero,
    trimmed: Duration.zero,
  );

  /// Whether [other] differs from this state in nothing but progress (see
  /// [withoutProgress]; apply it to both first).
  bool sameStructure(PlaybackState other) =>
      podcast == other.podcast &&
      episode == other.episode &&
      playing == other.playing &&
      loading == other.loading &&
      duration == other.duration &&
      error == other.error &&
      completed == other.completed &&
      seekCount == other.seekCount &&
      loadId == other.loadId &&
      speed == other.speed &&
      chapters == other.chapters &&
      effectsUnavailable == other.effectsUnavailable &&
      effectsApplied == other.effectsApplied &&
      sponsorSkip == other.sponsorSkip &&
      audioStarted == other.audioStarted &&
      waitingForNetwork == other.waitingForNetwork &&
      streaming == other.streaming &&
      stalled == other.stalled &&
      station == other.station &&
      liveTitle == other.liveTitle;

  PlaybackState copyWith({
    Podcast? podcast,
    Episode? episode,
    bool? playing,
    bool? loading,
    Duration? position,
    Duration? duration,
    Object? error,
    bool? completed,
    int? seekCount,
    int? loadId,
    double? speed,
    List<Chapter>? chapters,
    Duration? skipped,
    Duration? trimmed,
    bool? effectsUnavailable,
    bool? effectsApplied,
    SponsorSkip? sponsorSkip,
    bool? audioStarted,
    bool? waitingForNetwork,
    bool? streaming,
    bool? stalled,
    String? liveTitle,
    int? resumeCount,
    Duration? finishAt,
    bool clearFinishAt = false,
    bool clearError = false,
    bool clearLiveTitle = false,
  }) => PlaybackState(
    podcast: podcast ?? this.podcast,
    episode: episode ?? this.episode,
    playing: playing ?? this.playing,
    loading: loading ?? this.loading,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    error: clearError ? null : (error ?? this.error),
    completed: completed ?? this.completed,
    seekCount: seekCount ?? this.seekCount,
    loadId: loadId ?? this.loadId,
    speed: speed ?? this.speed,
    chapters: chapters ?? this.chapters,
    skipped: skipped ?? this.skipped,
    trimmed: trimmed ?? this.trimmed,
    effectsUnavailable: effectsUnavailable ?? this.effectsUnavailable,
    effectsApplied: effectsApplied ?? this.effectsApplied,
    sponsorSkip: sponsorSkip ?? this.sponsorSkip,
    audioStarted: audioStarted ?? this.audioStarted,
    waitingForNetwork: waitingForNetwork ?? this.waitingForNetwork,
    streaming: streaming ?? this.streaming,
    stalled: stalled ?? this.stalled,
    station: station,
    liveTitle: clearLiveTitle ? null : (liveTitle ?? this.liveTitle),
    resumeCount: resumeCount ?? this.resumeCount,
    finishAt: clearFinishAt ? null : (finishAt ?? this.finishAt),
  );
}

/// A player that can rebuild what it has loaded without playing it. Kept apart
/// from [EpisodePlayer]: only the audio session recovery needs it.
abstract interface class ReloadsPaused {
  /// Loads the current episode again at its current position and leaves it
  /// paused. Does nothing for a station or when nothing playable is loaded.
  ///
  /// What is pending (a reconnect, a retry, a play) ends at once, when this is
  /// called, and playback-state updates from the discarded source (completion
  /// included) are suppressed while it waits; the source is rebuilt once
  /// [after] completes (or fails), unless something else loaded or the player
  /// was disposed in the meantime.
  Future<void> reloadPaused([Future<void>? after]);
}

abstract interface class EpisodePlayer {
  /// The latest state.
  PlaybackState get state;

  /// Every state change, after [state] is updated.
  Stream<PlaybackState> get states;

  /// Loads [episode] and starts playing it. With [exactStart] it starts
  /// exactly where the saved state says, even at zero: the podcast's intro
  /// skip does not apply (a time link, S3).
  Future<void> play(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  });

  /// Loads [station] and starts playing it live, replacing whatever is
  /// loaded (the Up Next queue is not touched). The stream is reconnected
  /// automatically when it drops, a bounded number of times
  /// ([liveReconnectDelays]).
  Future<void> playStation(RadioStation station);

  Future<void> pause();

  /// Stops and forgets what is loaded (an episode or a station): the state
  /// goes back to nothing loaded, with a new [PlaybackState.loadId], the
  /// source is released and what the source still reports is ignored. Does
  /// nothing when nothing is loaded. Unlike [pause] the item no longer shows
  /// in the mini player, so it is what runs before the file behind it is
  /// deleted.
  Future<void> unload();

  /// Continues the loaded episode; retries it after an error. For a station it
  /// goes back to the live edge: a paused station is reconnected, not resumed.
  Future<void> resume();

  /// Moves within the episode. Does nothing for a station.
  Future<void> seek(Duration position);

  /// Sets the global playback speed, clamped to 0.5–3.0 and rounded to 0.1
  /// steps (pitch is preserved). It applies to the loaded episode now and to
  /// every episode played afterwards, except while the loaded podcast has a
  /// speed of its own (S10): that one wins until it is cleared or another
  /// episode loads, and the global speed is kept for later.
  Future<void> setSpeed(double speed);

  /// Sets the output volume, 0.0 to 1.0 (clamped; 1.0 is the default), for
  /// what plays now and everything loaded later, whichever engine plays. It
  /// is not the system volume and is not saved: a new player starts at 1.0.
  /// The sleep timer drives it to fade out. A failure is not a playback error.
  Future<void> setVolume(double volume);

  Future<void> dispose();
}

/// [position] moved by [delta] (negative goes back), kept within
/// `0..duration`; only the lower bound applies when [duration] is unknown.
Duration skipBy(Duration position, Duration delta, Duration? duration) {
  var target = position + delta;
  if (target < Duration.zero) target = Duration.zero;
  if (duration != null && target > duration) target = duration;
  return target;
}
