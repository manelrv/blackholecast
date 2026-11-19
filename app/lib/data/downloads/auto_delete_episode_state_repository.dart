import 'dart:async';

import '../../domain/download_manager.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast_repository.dart';

/// An [EpisodeStateRepository] that deletes an episode's download when the
/// episode is marked played and "Delete downloads after listening" is on
/// (S7).
///
/// Wrapping the repository covers every caller of `markPlayed`: the progress
/// tracker when an episode plays to its end, and any manual "mark as played".
/// The episode is marked first; a failing delete never fails the mark, and a
/// failing mark deletes nothing.
///
/// The file of the episode that is loaded (or loading) in the player is never
/// unlinked: a completion write that lands after the user replayed the
/// episode would otherwise delete the file being opened. Its deletion is
/// deferred until the player moves to another episode, has nothing loaded, or
/// the episode finished and nothing replays it, and then happens only if it is
/// still wanted (still played, the switch still on). [player] is looked up
/// lazily because the player itself needs this repository.
class AutoDeleteEpisodeStateRepository implements EpisodeStateRepository {
  AutoDeleteEpisodeStateRepository(
    this._inner,
    this._downloads,
    this._settings, {
    this._player,
  });

  final EpisodeStateRepository _inner;
  final DownloadManager _downloads;
  final PlaybackSettingsRepository _settings;
  final EpisodePlayer? Function()? _player;

  /// Deletions waiting for the player to let go of the episode.
  final _deferred = <(Uri, String)>{};
  StreamSubscription<PlaybackState>? _sub;
  var _disposed = false;

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) =>
      _inner.get(feedUrl, guid);

  @override
  Stream<Map<String, EpisodeState>> watchPodcast(Uri feedUrl) =>
      _inner.watchPodcast(feedUrl);

  @override
  Future<void> savePosition(Uri feedUrl, String guid, Duration position) =>
      _inner.savePosition(feedUrl, guid, position);

  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async {
    await _inner.markPlayed(feedUrl, guid);
    try {
      if (!(await _settings.watch().first).deleteAfterPlayed) return;
      final player = _currentPlayer();
      if (player != null && _inUse(player.state, feedUrl, guid)) {
        _defer(player, feedUrl, guid);
        return;
      }
      await _downloads.delete(feedUrl, guid);
    } catch (_) {
      // Best effort: the user can delete the download by hand.
    }
  }

  EpisodePlayer? _currentPlayer() {
    try {
      return _player?.call();
    } catch (_) {
      return null;
    }
  }

  /// Whether the player holds the episode: it is the loaded one and has not
  /// simply finished (a finished, stopped episode is not being opened).
  static bool _inUse(PlaybackState state, Uri feedUrl, String guid) {
    final episode = state.episode;
    final podcast = state.podcast;
    if (episode == null || podcast == null || episode.guid != guid) {
      return false;
    }
    if (normalizeFeedUrl(podcast.feedUrl) != normalizeFeedUrl(feedUrl)) {
      return false;
    }
    return !(state.completed && !state.playing && !state.loading);
  }

  void _defer(EpisodePlayer player, Uri feedUrl, String guid) {
    if (_disposed) return;
    _deferred.add((normalizeFeedUrl(feedUrl), guid));
    _sub ??= player.states.listen((state) => unawaited(_release(state)));
  }

  /// Runs the deferred deletions the player no longer blocks.
  Future<void> _release(PlaybackState state) async {
    if (_disposed) return;
    final ready = [
      for (final key in _deferred)
        if (!_inUse(state, key.$1, key.$2)) key,
    ];
    for (final key in ready) {
      _deferred.remove(key);
    }
    if (_deferred.isEmpty) {
      final sub = _sub;
      _sub = null;
      await sub?.cancel();
    }
    for (final (feedUrl, guid) in ready) {
      try {
        final wanted =
            (await _settings.watch().first).deleteAfterPlayed &&
            (await _inner.get(feedUrl, guid)).played;
        if (wanted && !_disposed) await _downloads.delete(feedUrl, guid);
      } catch (_) {
        // Best effort, as in [markPlayed].
      }
    }
  }

  /// Stops waiting for the player; deferred deletions are forgotten.
  Future<void> dispose() async {
    _disposed = true;
    _deferred.clear();
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }
}
