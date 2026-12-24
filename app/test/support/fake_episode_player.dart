import 'dart:async';

import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';

/// Player double for widget tests: records calls, plays no audio.
///
/// [play] moves to a playing state for the episode; [pause], [resume] and
/// [seek] update the state accordingly. Use [emit] to force any state.
class FakeEpisodePlayer implements EpisodePlayer {
  /// With [files] the player pins the episode it plays there, like the real
  /// one (the downloads never delete a pinned episode automatically).
  FakeEpisodePlayer({this.files});

  final LocalEpisodeFiles? files;
  (Uri, String)? _held;

  PlaybackState _state = PlaybackState.idle;
  final _changes = StreamController<PlaybackState>.broadcast();

  final playCalls = <(Podcast, Episode)>[];
  final stationCalls = <RadioStation>[];
  var pauseCalls = 0;

  /// Every volume set, in order.
  final volumeCalls = <double>[];

  /// `pause` and `volume:<v>` in the order they happened.
  final log = <String>[];
  var unloadCalls = 0;
  var resumeCalls = 0;
  final seekCalls = <Duration>[];
  final speedCalls = <double>[];
  var disposed = false;
  var _loads = 0;
  var _speed = defaultSpeed;

  /// The speed the player would use for the next episode.
  double get speed => _speed;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get states => _changes.stream;

  void emit(PlaybackState state) {
    _state = state;
    _changes.add(state);
  }

  @override
  Future<void> play(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  }) async {
    playCalls.add((podcast, episode));
    final key = (podcast.feedUrl, episode.guid);
    final old = _held;
    if (old != key) {
      _held = key;
      files?.pin(key.$1, key.$2);
      if (old != null) files?.unpin(old.$1, old.$2);
    }
    emit(
      PlaybackState(
        podcast: podcast,
        episode: episode,
        playing: true,
        duration: episode.duration,
        loadId: ++_loads,
        speed: _speed,
      ),
    );
  }

  @override
  Future<void> playStation(RadioStation station) async {
    stationCalls.add(station);
    final (podcast, episode) = liveItemOf(station);
    emit(
      PlaybackState(
        podcast: podcast,
        episode: episode,
        station: station,
        playing: true,
        loadId: ++_loads,
        streaming: true,
      ),
    );
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    log.add('pause');
    emit(_state.copyWith(playing: false));
  }

  @override
  Future<void> unload() async {
    unloadCalls++;
    final held = _held;
    _held = null;
    if (held != null) files?.unpin(held.$1, held.$2);
    emit(PlaybackState(loadId: ++_loads, speed: _speed));
  }

  @override
  Future<void> resume() async {
    resumeCalls++;
    emit(_state.copyWith(playing: true, resumeCount: _state.resumeCount + 1));
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls.add(position);
    emit(_state.copyWith(position: position, seekCount: _state.seekCount + 1));
  }

  @override
  Future<void> setSpeed(double speed) async {
    speedCalls.add(speed);
    _speed = normalizeSpeed(speed);
    if (_state.episode != null) emit(_state.copyWith(speed: _speed));
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls.add(volume);
    log.add('volume:$volume');
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    final held = _held;
    _held = null;
    if (held != null) files?.unpin(held.$1, held.$2);
    await _changes.close();
  }
}
