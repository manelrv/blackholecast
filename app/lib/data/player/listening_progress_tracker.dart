import 'dart:async';

import '../../domain/clip_player.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';

/// How far playback must advance before the position is saved again.
const saveInterval = Duration(seconds: 5);

/// Persists listening progress by watching an [EpisodePlayer].
///
/// Saves the position at most every [saveInterval] of playback (driven by the
/// reported position, not a timer), on pause, on seek, and for the previous
/// episode when another one starts. An episode that plays to its end is marked
/// played, and nothing is saved for it afterwards until it is played again.
/// An episode that is still loading is never saved: its position is not
/// known yet, and saving would overwrite the stored one. [flush] saves the
/// current position on demand under the same rules.
class ListeningProgressTracker {
  ListeningProgressTracker(this._player, this._states, {ClipActivity? clips})
    : _clips = clips {
    final player = _player;
    _previous = player.state;
    _start(player.state);
    _sub = player.states.listen(_onState);
    _clipSub = clips?.changes.listen((clip) {
      if (clip == null) _resync();
    });
  }

  /// While a clip plays (a preview) the player is not followed: nothing is
  /// saved, and the position it ends at is the resume point, not progress.
  final ClipActivity? _clips;
  StreamSubscription<Object?>? _clipSub;

  final EpisodePlayer _player;
  final EpisodeStateRepository _states;
  late final StreamSubscription<PlaybackState> _sub;
  var _disposed = false;

  /// Keeps writes in order; failures are dropped so playback is unaffected.
  Future<void> _writes = Future.value();

  late PlaybackState _previous;
  Uri? _feed;
  String? _guid;

  /// The last position that was saved or seen at the start.
  var _anchor = Duration.zero;
  var _playable = false;
  var _finished = false;
  var _loadId = 0;

  void _write(Future<void> Function() write) {
    _writes = _writes.then((_) => write()).catchError((Object _) {});
  }

  void _start(PlaybackState s) {
    _feed = s.podcast?.feedUrl;
    _guid = s.episode?.guid;
    _loadId = s.loadId;
    _anchor = s.position;
    _playable = false;
    _finished = false;
  }

  void _save(Duration position) {
    final feed = _feed;
    final guid = _guid;
    if (feed == null || guid == null) return;
    _anchor = position;
    _write(() => _states.savePosition(feed, guid, position));
  }

  /// A clip ended: the player is followed again from where it is now. The same
  /// load goes on from the current position without a save (the clip changed
  /// nothing); anything else is handled as the switch it is.
  void _resync() {
    if (_disposed) return;
    final s = _player.state;
    final same =
        s.episode != null &&
        s.podcast?.feedUrl == _feed &&
        s.episode?.guid == _guid &&
        s.loadId == _loadId;
    if (same) {
      _previous = s;
      _anchor = s.position;
    } else {
      _onState(s);
    }
  }

  void _onState(PlaybackState s) {
    if (_disposed || _clips?.active != null) return;
    final previous = _previous;
    _previous = s;

    if (s.live) {
      // A station is no episode: nothing is saved or marked played for it.
      // The episode it replaces keeps the last position it had.
      if (!previous.live && _playable && !_finished && previous.audioStarted) {
        _save(previous.position);
      }
      _feed = null;
      _guid = null;
      _loadId = s.loadId;
      _playable = false;
      _finished = false;
      return;
    }

    final sameEpisode =
        s.episode != null &&
        s.podcast?.feedUrl == _feed &&
        s.episode?.guid == _guid;
    if (!sameEpisode) {
      // Switching: keep the last position of the episode left behind.
      if (_playable && !_finished && previous.audioStarted) {
        _save(previous.position);
      }
      _start(s);
      return;
    }

    if (s.loadId != _loadId) {
      // The same episode loaded again: its position is unknown until ready.
      _start(s);
      return;
    }
    if (_finished) {
      // A new play of the same episode starts with completed cleared.
      if (!s.completed) _start(s);
      return;
    }
    if (s.completed) {
      // The player reports no end before the audio started, except the one
      // from the real saved start (inside the outro).
      _finished = true;
      final feed = _feed!;
      final guid = _guid!;
      _write(() => _states.markPlayed(feed, guid));
      return;
    }
    if (!s.audioStarted) {
      // A phantom position (I28): nothing is saved, nothing is progress.
      _anchor = s.position;
      return;
    }
    if (s.loading) {
      // The start position is reported while loading: not a jump.
      _anchor = s.position;
      return;
    }
    _playable = true;

    final moved = (s.position - _anchor).abs() >= saveInterval;
    final paused = previous.playing && !s.playing;
    final sought = s.seekCount != previous.seekCount;
    if (sought || (paused && s.position != _anchor) || (s.playing && moved)) {
      _save(s.position);
    }
  }

  /// Saves the current position now, for when the app goes to the background
  /// or playback stops. Completes once the write is stored.
  ///
  /// Same guards as the automatic saves: nothing for an episode that is
  /// loading, was superseded by a newer load or has completed, and nothing
  /// when the position is already saved.
  Future<void> flush() {
    final s = _player.state;
    final current =
        !_disposed &&
        _clips?.active == null &&
        _playable &&
        !_finished &&
        s.episode != null &&
        s.podcast?.feedUrl == _feed &&
        s.episode?.guid == _guid &&
        s.loadId == _loadId &&
        !s.loading &&
        s.audioStarted &&
        !s.completed;
    if (current && s.position != _anchor) _save(s.position);
    return _writes;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _sub.cancel();
    await _clipSub?.cancel();
  }
}
