import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;

import '../../domain/episode_player.dart';
import '../../domain/playback_settings.dart';

/// The system media item for [state]; null while nothing is loaded.
///
/// The id is the enclosure URL, the album the podcast title and the artist the
/// podcast author. The art is the episode image, else the podcast cover.
audio.MediaItem? mediaItemFor(PlaybackState state) {
  final episode = state.episode;
  if (episode == null) return null;
  final podcast = state.podcast;
  return audio.MediaItem(
    id: episode.enclosure.url.toString(),
    title: episode.title,
    album: podcast?.title,
    artist: podcast?.author,
    artUri: episode.imageUrl ?? podcast?.imageUrl,
    duration: state.duration,
  );
}

/// The system playback state for [state]: controls, actions, processing state
/// and position. Nothing loaded is idle, without controls.
audio.PlaybackState playbackStateFor(PlaybackState state) {
  if (state.episode == null) {
    return audio.PlaybackState(
      processingState: audio.AudioProcessingState.idle,
    );
  }
  final failed = state.error != null;
  final playing = state.playing && !failed;
  return audio.PlaybackState(
    controls: [
      audio.MediaControl.rewind,
      if (playing) audio.MediaControl.pause else audio.MediaControl.play,
      audio.MediaControl.fastForward,
    ],
    systemActions: const {
      audio.MediaAction.seek,
      audio.MediaAction.seekBackward,
      audio.MediaAction.seekForward,
    },
    androidCompactActionIndices: const [0, 1, 2],
    processingState: failed
        ? audio.AudioProcessingState.error
        : state.completed
        ? audio.AudioProcessingState.completed
        : state.loading
        ? audio.AudioProcessingState.loading
        : audio.AudioProcessingState.ready,
    playing: playing,
    updatePosition: state.position,
    speed: state.speed,
    errorMessage: failed ? '${state.error}' : null,
  );
}

/// Exposes an [EpisodePlayer] to the system: lock screen, notification and
/// headset buttons. It owns no audio; it mirrors the player's state and turns
/// system commands into player calls.
///
/// [flush] saves the listening position right away; it runs on [stop].
///
/// Rewind, fast-forward and the headset previous/next buttons skip by the
/// intervals in [settings], read at the moment of each skip; without
/// [settings] the defaults (15 s back, 30 s ahead) apply.
class EpisodeAudioHandler extends audio.BaseAudioHandler
    with audio.SeekHandler {
  EpisodeAudioHandler(this._player, {required this._flush, this._settings}) {
    _publish(_player.state);
    _sub = _player.states.listen(_publish);
  }

  final EpisodePlayer _player;
  final Future<void> Function() _flush;
  final PlaybackSettingsRepository? _settings;
  late final StreamSubscription<PlaybackState> _sub;

  void _publish(PlaybackState state) {
    final item = mediaItemFor(state);
    if (item != mediaItem.value) mediaItem.add(item);
    playbackState.add(playbackStateFor(state));
  }

  /// Stops mirroring the player.
  Future<void> dispose() => _sub.cancel();

  bool get _loaded => _player.state.episode != null;

  @override
  Future<void> play() async {
    if (_loaded) await _player.resume();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.pause();
    await _flush();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  Future<PlaybackSettings> _currentSettings() async {
    final settings = _settings;
    if (settings == null) return const PlaybackSettings();
    try {
      return await settings.watch().first;
    } catch (_) {
      return const PlaybackSettings();
    }
  }

  Future<void> _skip({required bool forward}) async {
    if (!_loaded) return;
    final settings = await _currentSettings();
    if (!_loaded) return;
    final delta = forward
        ? settings.skipForwardDuration
        : -settings.skipBackDuration;
    final state = _player.state;
    await _player.seek(skipBy(state.position, delta, state.duration));
  }

  @override
  Future<void> rewind() => _skip(forward: false);

  @override
  Future<void> fastForward() => _skip(forward: true);

  @override
  Future<void> skipToPrevious() => rewind();

  @override
  Future<void> skipToNext() => fastForward();
}
