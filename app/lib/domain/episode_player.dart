/// Playback of one episode at a time.
///
/// Pure Dart: implementations (just_audio, fakes) live outside `domain/`.
library;

import 'podcast.dart';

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

  PlaybackState copyWith({
    Podcast? podcast,
    Episode? episode,
    bool? playing,
    bool? loading,
    Duration? position,
    Duration? duration,
    Object? error,
    bool clearError = false,
  }) => PlaybackState(
    podcast: podcast ?? this.podcast,
    episode: episode ?? this.episode,
    playing: playing ?? this.playing,
    loading: loading ?? this.loading,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    error: clearError ? null : (error ?? this.error),
  );
}

abstract interface class EpisodePlayer {
  /// The latest state.
  PlaybackState get state;

  /// Every state change, after [state] is updated.
  Stream<PlaybackState> get states;

  /// Loads [episode] and starts playing it.
  Future<void> play(Podcast podcast, Episode episode);

  Future<void> pause();

  /// Continues the loaded episode; retries it after an error.
  Future<void> resume();

  Future<void> seek(Duration position);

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
