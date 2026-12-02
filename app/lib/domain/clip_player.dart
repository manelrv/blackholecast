/// Plays a highlight clip (`podcast:soundbite`) of an episode: the episode
/// from the clip's start, paused when the clip's length has played.
///
/// Pure Dart: it drives an [EpisodePlayer] and adds no playback mode to it.
library;

import 'dart:async';

import 'episode_player.dart';
import 'episode_state_repository.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// The clip being played: [guid] of the episode of [feedUrl] (normalized) from
/// [start] to [end].
class ActiveClip {
  const ActiveClip({
    required this.feedUrl,
    required this.guid,
    required this.start,
    required this.end,
  });

  final Uri feedUrl;
  final String guid;
  final Duration start;
  final Duration end;

  Duration get length => end - start;

  bool isFor(Podcast podcast, Episode episode, Soundbite clip) =>
      guid == episode.guid &&
      feedUrl == normalizeFeedUrl(podcast.feedUrl) &&
      start == clip.start &&
      end == clip.start + clip.duration;

  @override
  bool operator ==(Object other) =>
      other is ActiveClip &&
      other.feedUrl == feedUrl &&
      other.guid == guid &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(feedUrl, guid, start, end);
}

/// Whether a clip is playing, for the observers that must not count it.
abstract interface class ClipActivity {
  /// The clip playing now; null when none.
  ActiveClip? get active;

  /// Every change of [active].
  Stream<ActiveClip?> get changes;
}

/// Plays highlight clips as previews. While a clip is [active] the progress
/// tracker, the history recorder and the statistics ignore the player (they
/// take a [ClipActivity]), so a clip saves no position, marks nothing played,
/// adds no history entry and counts no listening time. The controller itself
/// never writes the episode's state: it only reads it, to know the resume
/// point to give back.
///
/// When the clip has played out the player is paused and moved back to the
/// resume point: the position the loaded episode had before the clip, or the
/// saved position (zero for a played episode) when the clip loaded the
/// episode. Anything else the listener does ends the clip and leaves the
/// player as it is: another episode, a seek away from the clip, or tapping
/// play on the normal player after pausing the clip (then the observers
/// follow the player again from that moment).
class ClipController implements ClipActivity {
  /// [states] is resolved when a clip loads an episode, not before, so
  /// following the player never opens the database.
  ClipController(this._player, {required this._states});

  final EpisodePlayer _player;
  final EpisodeStateRepository Function() _states;

  /// How far past the end of the clip a position can be and still count as the
  /// clip having played out; a jump further than this is the listener
  /// seeking, and ends the clip without pausing.
  static const _overshoot = Duration(seconds: 3);

  /// How far before the start a position can be before it is the listener
  /// seeking back.
  static const _slack = Duration(seconds: 1);

  final _changes = StreamController<ActiveClip?>.broadcast();
  StreamSubscription<PlaybackState>? _sub;
  ActiveClip? _active;
  var _started = false;
  var _inside = false;
  var _loadId = 0;
  var _run = 0;

  /// Where the player goes back to when the clip has played out.
  Duration? _restore;

  /// The clip is playing out: its own pause and seek are not the listener's.
  var _ending = false;

  /// The player was playing at the last state of the clip's episode.
  var _wasPlaying = false;

  /// This controller started or resumed playback and its first `playing`
  /// state has not come yet; a `playing` state without it is the listener.
  var _expectPlay = false;

  @override
  ActiveClip? get active => _active;

  @override
  Stream<ActiveClip?> get changes => _changes.stream;

  /// Plays [clip] of [episode]: seeks when it is the loaded episode, else
  /// loads it (from where it was saved, then seeks to the clip's start).
  /// Another clip replaces it.
  Future<void> play(Podcast podcast, Episode episode, Soundbite clip) async {
    final run = ++_run;
    final key = normalizeFeedUrl(podcast.feedUrl);
    final loaded = _player.state;
    final alreadyLoaded =
        loaded.episode?.guid == episode.guid &&
        loaded.podcast != null &&
        normalizeFeedUrl(loaded.podcast!.feedUrl) == key;
    final continuing =
        _active != null &&
        _active!.feedUrl == key &&
        _active!.guid == episode.guid;
    // Set before anything is awaited: the observers stop following the player
    // from here.
    _set(
      ActiveClip(
        feedUrl: key,
        guid: episode.guid,
        start: clip.start,
        end: clip.start + clip.duration,
      ),
    );
    _started = alreadyLoaded;
    _inside = false;
    _ending = false;
    _loadId = loaded.loadId;
    _wasPlaying = alreadyLoaded && loaded.playing;
    _expectPlay = !_wasPlaying;
    await _sub?.cancel();
    _sub = _player.states.listen(_onState);
    try {
      if (alreadyLoaded) {
        // A second clip of the same episode keeps the first one's resume point.
        if (!continuing) _restore = loaded.position;
        await _player.seek(clip.start);
        if (!_player.state.playing) await _player.resume();
      } else {
        final saved = await _states().get(podcast.feedUrl, episode.guid);
        if (run != _run) return;
        _restore = saved.played ? Duration.zero : saved.position;
        await _player.play(podcast, episode, exactStart: true);
        await _player.seek(clip.start);
      }
    } catch (_) {
      if (run == _run) _finish();
      rethrow;
    }
  }

  /// Continues the clip after it was paused.
  Future<void> resume() {
    _expectPlay = true;
    return _player.resume();
  }

  void _onState(PlaybackState state) {
    final clip = _active;
    if (clip == null || _ending) return;
    final same =
        state.episode?.guid == clip.guid &&
        state.podcast != null &&
        normalizeFeedUrl(state.podcast!.feedUrl) == clip.feedUrl;
    if (!same) {
      // States of the episode that was playing before the clip's own loads
      // come first; after it loaded, any other episode ends the clip.
      if (_started) _finish();
      return;
    }
    if (!_started) {
      _started = true;
      _loadId = state.loadId;
    } else if (state.loadId != _loadId) {
      _finish();
      return;
    }
    if (state.completed) {
      _finish();
      return;
    }
    if (state.playing) {
      if (!_wasPlaying && !_expectPlay) {
        // The listener pressed play on the normal player.
        _finish();
        return;
      }
      _expectPlay = false;
    }
    _wasPlaying = state.playing;
    final position = state.position;
    if (position >= clip.end) {
      // Before the position has been seen inside the clip it may still be the
      // one of the episode as it was loaded.
      if (!_inside) return;
      if (position - clip.end <= _overshoot) {
        unawaited(_playOut(_run));
      } else {
        _finish();
      }
    } else if (position >= clip.start - _slack) {
      _inside = true;
    } else if (_inside) {
      _finish();
    }
  }

  /// The clip has played: pauses and goes back to the resume point, then ends.
  /// The observers still ignore the player while it does.
  Future<void> _playOut(int run) async {
    _ending = true;
    try {
      await _player.pause();
      final back = _restore;
      if (back != null) await _player.seek(back);
    } catch (_) {
      // The clip is over either way.
    } finally {
      if (run == _run) {
        _ending = false;
        _finish();
      }
    }
  }

  void _finish() {
    unawaited(_sub?.cancel());
    _sub = null;
    _restore = null;
    _set(null);
  }

  void _set(ActiveClip? clip) {
    if (_active == clip) return;
    _active = clip;
    if (!_changes.isClosed) _changes.add(clip);
  }

  /// Stops following the player.
  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    _active = null;
    await _changes.close();
  }
}
