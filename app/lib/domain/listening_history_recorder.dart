/// Puts episodes into the listening history as they are listened to (S2, S3).
library;

import 'dart:async';

import 'clip_player.dart';
import 'episode_player.dart';
import 'listening_history.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// Watches an [EpisodePlayer] and records the loaded episode in the
/// [HistoryRepository] once it has played [threshold] (30 s by default) of
/// actual playback in one load.
///
/// Only playback counts: the media time that passes while the player is
/// playing and neither loading nor rebuffering, in steps between two states of
/// the same load that start while playing (so the update that reports a pause
/// still adds the stretch before it). A seek (`PlaybackState.seekCount`) never counts, nor does the
/// jump it makes; a load that starts from a saved position counts from there
/// (the start position is reported while loading, so it is free). Media time,
/// not wall time: at 2x, 30 s of wall clock is 60 s of the episode. Silence
/// that trimming removed (the increase of `PlaybackState.trimmed`) is not
/// listened to, so each step first loses it, like the statistics do; trimmed
/// time that arrives before or after the position advance that includes it is
/// taken from the next advance.
///
/// A load is recorded once. Loading the same episode again (a new
/// `PlaybackState.loadId`) starts counting from zero and moves the entry to
/// now when it gets there. The snapshot comes from the podcast and episode of
/// the load. A store that fails is ignored: playback and the next listen are
/// unaffected. Episodes shorter than the threshold are never recorded.
///
/// It never reads or writes the listening position, played state or
/// downloads.
class ListeningHistoryRecorder {
  ListeningHistoryRecorder(
    this._player,
    this._history, {
    ClipActivity? clips,
    this.threshold = historyListenThreshold,
  }) : _clips = clips {
    _previous = _player.state;
    _sub = _player.states.listen(_onState);
    _clipSub = clips?.changes.listen((clip) {
      if (clip == null) _previous = _player.state;
    });
  }

  /// While a clip plays (a preview) nothing is counted; when it ends the
  /// player is followed again from where it is.
  final ClipActivity? _clips;
  StreamSubscription<Object?>? _clipSub;

  final EpisodePlayer _player;
  final HistoryRepository _history;
  final Duration threshold;
  late final StreamSubscription<PlaybackState> _sub;
  late PlaybackState _previous;
  var _disposed = false;

  var _listened = Duration.zero;
  var _recorded = false;

  /// Removed silence that no position advance took yet.
  var _carriedTrim = Duration.zero;

  /// Keeps writes in order; failures are dropped.
  Future<void> _writes = Future.value();

  /// A station (live) is never a load that counts toward the history.
  static bool _sameLoad(PlaybackState a, PlaybackState b) =>
      !a.live &&
      !b.live &&
      a.episode != null &&
      b.episode != null &&
      a.loadId == b.loadId &&
      a.episode!.guid == b.episode!.guid &&
      a.podcast?.feedUrl != null &&
      b.podcast?.feedUrl != null &&
      normalizeFeedUrl(a.podcast!.feedUrl) ==
          normalizeFeedUrl(b.podcast!.feedUrl);

  void _onState(PlaybackState s) {
    if (_disposed || _clips?.active != null) return;
    final previous = _previous;
    _previous = s;
    if (!_sameLoad(previous, s)) {
      _listened = Duration.zero;
      _recorded = false;
      _carriedTrim = Duration.zero;
      return;
    }
    if (_recorded) return;
    if (s.seekCount != previous.seekCount) _carriedTrim = Duration.zero;
    final trimmed = s.trimmed - previous.trimmed;
    if (trimmed > Duration.zero) _carriedTrim += trimmed;
    // The step counts when playback was running at its start and the new
    // state is not loading: the update that reports a pause may also carry the
    // last stretch played before it. A position reported while loading (the
    // start position of a load, a rebuffer) never counts.
    final playedThrough =
        previous.playing &&
        !previous.loading &&
        !s.loading &&
        previous.audioStarted &&
        s.audioStarted &&
        s.error == null &&
        s.seekCount == previous.seekCount;
    if (!playedThrough) return;
    var advance = s.position - previous.position;
    if (advance <= Duration.zero) return;
    if (_carriedTrim > Duration.zero) {
      final absorbed = _carriedTrim < advance ? _carriedTrim : advance;
      advance -= absorbed;
      _carriedTrim -= absorbed;
    }
    _listened += advance;
    if (_listened < threshold) return;
    _recorded = true;
    final podcast = s.podcast!;
    final episode = s.episode!;
    final duration = s.duration;
    _writes = _writes
        .then((_) => _history.record(podcast, episode, duration: duration))
        .catchError((Object _) {});
  }

  /// Completes when the writes queued so far are done.
  Future<void> flush() => _writes;

  Future<void> dispose() async {
    _disposed = true;
    await _sub.cancel();
    await _clipSub?.cancel();
  }
}
