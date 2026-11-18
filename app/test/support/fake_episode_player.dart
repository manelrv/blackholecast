import 'dart:async';

import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';

/// Player double for widget tests: records calls, plays no audio.
///
/// [play] moves to a playing state for the episode; [pause], [resume] and
/// [seek] update the state accordingly. Use [emit] to force any state.
class FakeEpisodePlayer implements EpisodePlayer {
  PlaybackState _state = PlaybackState.idle;
  final _changes = StreamController<PlaybackState>.broadcast();

  final playCalls = <(Podcast, Episode)>[];
  var pauseCalls = 0;
  var resumeCalls = 0;
  final seekCalls = <Duration>[];
  var disposed = false;
  var _loads = 0;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get states => _changes.stream;

  void emit(PlaybackState state) {
    _state = state;
    _changes.add(state);
  }

  @override
  Future<void> play(Podcast podcast, Episode episode) async {
    playCalls.add((podcast, episode));
    emit(
      PlaybackState(
        podcast: podcast,
        episode: episode,
        playing: true,
        duration: episode.duration,
        loadId: ++_loads,
      ),
    );
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    emit(_state.copyWith(playing: false));
  }

  @override
  Future<void> resume() async {
    resumeCalls++;
    emit(_state.copyWith(playing: true));
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls.add(position);
    emit(_state.copyWith(position: position, seekCount: _state.seekCount + 1));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _changes.close();
  }
}
