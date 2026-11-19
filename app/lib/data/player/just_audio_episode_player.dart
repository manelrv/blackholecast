import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../../domain/download_manager.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'playback_mapping.dart';

/// [EpisodePlayer] over just_audio. Foreground playback only.
///
/// With [states], an episode starts where it was left (from zero when it was
/// played). Saving progress is not done here: see `ListeningProgressTracker`.
///
/// With [localFiles], a downloaded episode plays from its local file (offline
/// works); when the file is gone, or cannot be opened, it streams as usual.
class JustAudioEpisodePlayer implements EpisodePlayer {
  JustAudioEpisodePlayer({AudioPlayer? audio, this._states, this._localFiles})
    : _audio = audio ?? AudioPlayer() {
    _subs = [
      _audio.playerStateStream.listen(
        (s) => _audioUpdate(
          (state) => applyProcessing(
            state,
            playing: s.playing,
            processing: s.processingState,
          ),
        ),
        onError: _fail,
      ),
      _audio.positionStream.listen(
        (p) => _audioUpdate((state) => state.copyWith(position: p)),
        onError: _fail,
      ),
      _audio.durationStream.listen(
        (d) => _audioUpdate(
          (state) => state.copyWith(
            duration: resolveDuration(state.episode?.duration, d),
          ),
        ),
        onError: _fail,
      ),
      _audio.playbackEventStream.listen((_) {}, onError: _audioFail),
      // just_audio reports playback failures as data events here.
      _audio.errorStream.listen(_audioFail, onError: _audioFail),
    ];
  }

  final AudioPlayer _audio;
  final EpisodeStateRepository? _states;
  final LocalEpisodeFiles? _localFiles;
  late final List<StreamSubscription<Object?>> _subs;
  final _changes = StreamController<PlaybackState>.broadcast();
  PlaybackState _state = PlaybackState.idle;
  var _disposed = false;

  /// The episode held through [LocalEpisodeFiles.pin]: the last one asked to
  /// play, until a different one replaces it or the player is disposed.
  (Uri, String)? _pinned;

  /// Speed of the loaded episode and of every later one.
  var _speed = defaultSpeed;

  /// Identifies the latest [play] call; older loads are ignored.
  var _generation = 0;

  /// True once the latest [play] has handed its URL to the audio player. Until
  /// then the audio streams still describe the previous source and are ignored.
  var _sourceLoading = false;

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

  /// [_update] for events of the audio player: only once this episode's own
  /// source is loading.
  void _audioUpdate(PlaybackState Function(PlaybackState) change) {
    if (_sourceLoading) _update(change);
  }

  void _audioFail(Object error, [StackTrace? stack]) {
    if (_sourceLoading) _fail(error, stack);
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
    // A closed player takes no new request (and so pins nothing).
    if (_disposed) return;
    final generation = ++_generation;
    _pin(podcast, episode);
    _sourceLoading = false;
    // The previous episode must not keep playing while the new one is read.
    unawaited(_audio.pause().catchError((Object _) {}));
    _set(
      PlaybackState(
        loadId: generation,
        speed: _speed,
        podcast: podcast,
        episode: episode,
        playing: true,
        loading: true,
        duration: episode.duration,
      ),
    );
    try {
      final start = await _startPosition(podcast, episode);
      if (generation != _generation) return;
      if (start > Duration.zero) _update((s) => s.copyWith(position: start));
      final initial = start > Duration.zero ? start : null;
      final local = await _localPath(podcast, episode);
      if (generation != _generation) return;
      _sourceLoading = true;
      var loaded = false;
      if (local != null) {
        try {
          await _audio.setFilePath(local, initialPosition: initial);
          loaded = true;
        } catch (_) {
          // The file cannot be opened: stream the episode instead.
          if (generation != _generation) return;
          _update((s) => s.copyWith(clearError: true));
        }
        if (generation != _generation) return;
      }
      if (!loaded) {
        await _audio.setUrl(
          episode.enclosure.url.toString(),
          initialPosition: initial,
        );
        if (generation != _generation) return;
      }
      _startPlayback();
    } catch (e, st) {
      if (generation != _generation) return;
      _fail(e, st);
    }
  }

  /// Where to start: the saved position, zero for a played episode or when
  /// the state cannot be read.
  Future<Duration> _startPosition(Podcast podcast, Episode episode) async {
    final states = _states;
    if (states == null) return Duration.zero;
    try {
      final saved = await states.get(podcast.feedUrl, episode.guid);
      return saved.played ? Duration.zero : saved.position;
    } catch (_) {
      return Duration.zero;
    }
  }

  /// Holds [episode] for the downloads (they never delete it automatically
  /// while it is held) before its file is looked up, and releases the one it
  /// replaces. The new one goes first: releasing never runs a deletion that
  /// was waiting for the same episode.
  void _pin(Podcast podcast, Episode episode) {
    final files = _localFiles;
    if (files == null) return;
    final key = (normalizeFeedUrl(podcast.feedUrl), episode.guid);
    final old = _pinned;
    if (old == key) return;
    _pinned = key;
    files.pin(key.$1, key.$2);
    if (old != null) files.unpin(old.$1, old.$2);
  }

  /// The downloaded file of the episode, null when it is not downloaded or
  /// the lookup fails.
  Future<String?> _localPath(Podcast podcast, Episode episode) async {
    final files = _localFiles;
    if (files == null) return null;
    try {
      return await files.localPath(podcast.feedUrl, episode.guid);
    } catch (_) {
      return null;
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
  Future<void> seek(Duration position) => _guard(() async {
    await _audio.seek(position);
    _update((s) => s.copyWith(position: position, seekCount: s.seekCount + 1));
  });

  @override
  Future<void> setSpeed(double speed) {
    _speed = normalizeSpeed(speed);
    final applied = _speed;
    return _guard(() async {
      await _audio.setSpeed(applied);
      _update((s) => s.copyWith(speed: applied));
    });
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _generation++; // loads in flight give up
    final held = _pinned;
    _pinned = null;
    if (held != null) _localFiles?.unpin(held.$1, held.$2);
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _audio.dispose();
    await _changes.close();
  }
}
