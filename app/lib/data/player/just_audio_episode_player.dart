import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../../domain/episode_player.dart';
import '../../domain/podcast.dart';
import 'playback_mapping.dart';

/// [EpisodePlayer] over just_audio. Foreground playback only.
class JustAudioEpisodePlayer implements EpisodePlayer {
  JustAudioEpisodePlayer({AudioPlayer? audio})
    : _audio = audio ?? AudioPlayer() {
    _subs = [
      _audio.playerStateStream.listen(
        (s) => _update(
          (state) => applyProcessing(
            state,
            playing: s.playing,
            processing: s.processingState,
          ),
        ),
        onError: _fail,
      ),
      _audio.positionStream.listen(
        (p) => _update((state) => state.copyWith(position: p)),
        onError: _fail,
      ),
      _audio.durationStream.listen(
        (d) => _update(
          (state) => state.copyWith(
            duration: resolveDuration(state.episode?.duration, d),
          ),
        ),
        onError: _fail,
      ),
      _audio.playbackEventStream.listen((_) {}, onError: _fail),
      // just_audio reports playback failures as data events here.
      _audio.errorStream.listen(_fail, onError: _fail),
    ];
  }

  final AudioPlayer _audio;
  late final List<StreamSubscription<Object?>> _subs;
  final _changes = StreamController<PlaybackState>.broadcast();
  PlaybackState _state = PlaybackState.idle;
  var _disposed = false;

  /// Identifies the latest [play] call; older loads are ignored.
  var _generation = 0;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get states => _changes.stream;

  void _set(PlaybackState next) {
    if (_disposed) return;
    _state = next;
    _changes.add(next);
  }

  /// Ignores late events while nothing is loaded.
  void _update(PlaybackState Function(PlaybackState) change) {
    if (_state.episode == null) return;
    _set(change(_state));
  }

  void _fail(Object error, [StackTrace? _]) {
    if (error is PlayerInterruptedException) return;
    _update(
      (s) =>
          s.copyWith(error: errorFrom(error), playing: false, loading: false),
    );
  }

  @override
  Future<void> play(Podcast podcast, Episode episode) async {
    final generation = ++_generation;
    _set(
      PlaybackState(
        podcast: podcast,
        episode: episode,
        playing: true,
        loading: true,
        duration: episode.duration,
      ),
    );
    try {
      await _audio.setUrl(episode.enclosure.url.toString());
      if (generation != _generation) return;
      _startPlayback();
    } catch (e, st) {
      if (generation != _generation) return;
      _fail(e, st);
    }
  }

  /// Completes when playback stops, so it is not awaited.
  void _startPlayback() => unawaited(_audio.play().catchError(_fail));

  /// Runs a player command, turning a failure into [PlaybackState.error].
  Future<void> _guard(Future<void> Function() command) async {
    try {
      await command();
    } catch (e, st) {
      _fail(e, st);
    }
  }

  @override
  Future<void> pause() => _guard(_audio.pause);

  @override
  Future<void> resume() {
    final podcast = _state.podcast;
    final episode = _state.episode;
    if (_state.error != null && podcast != null && episode != null) {
      return play(podcast, episode);
    }
    _startPlayback();
    return Future.value();
  }

  @override
  Future<void> seek(Duration position) => _guard(() => _audio.seek(position));

  @override
  Future<void> dispose() async {
    _disposed = true;
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _audio.dispose();
    await _changes.close();
  }
}
