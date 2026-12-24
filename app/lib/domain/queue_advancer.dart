/// Moves playback through the Up Next queue (S6, S7).
///
/// Pure Dart: it only talks to the [EpisodePlayer], [QueueRepository] and
/// [PlaybackSettingsRepository] interfaces and the [SleepTimer].
library;

import 'dart:async';

import 'episode_player.dart';
import 'episode_state_repository.dart';
import 'listening_history.dart';
import 'playback_settings.dart';
import 'podcast.dart';
import 'podcast_repository.dart';
import 'queue_repository.dart';
import 'radio_station.dart';
import 'sleep_timer.dart';
import 'up_next.dart';

/// How far into the current item "Previous" still counts as "I just jumped
/// here": under it, Previous goes back to the item played before; from it on,
/// Previous restarts the current item (previous-episode S2). Generous on
/// purpose: an accidental Next is often noticed only after the next episode's
/// intro, and restarting is rarely needed (the skip-back button exists).
const previousRestartThreshold = Duration(seconds: 30);

/// How many items the session remembers for [QueueAdvancer.previous].
const _previousStackLimit = 50;

/// One thing that played: an episode (or file of My files) with its podcast,
/// or a radio [station] (then [podcast] and [episode] are its live item).
class _Played {
  const _Played(this.podcast, this.episode, this.station);

  final Podcast podcast;
  final Episode episode;
  final RadioStation? station;

  bool sameItem(_Played other) {
    final a = station;
    final b = other.station;
    if (a != null || b != null) return a != null && b != null && a.id == b.id;
    return episode.guid == other.episode.guid &&
        normalizeFeedUrl(podcast.feedUrl) ==
            normalizeFeedUrl(other.podcast.feedUrl);
  }
}

/// Plays queued episodes: automatically when the current one completes, and on
/// request (the "Next episode" button, the headset in "change episode" mode,
/// the Android notification control).
///
/// One instance serves the whole app, because it is the one that reacts to a
/// completion. When an episode completes (the progress tracker has already
/// marked it played) it starts the first queued episode and removes it from
/// the queue, unless:
///
/// - the "play next in queue automatically" setting is off (read at that
///   moment),
/// - the sleep timer was set to stop at the end of this episode (the timer
///   pauses; nothing advances), or
/// - the player moved to another load in the meantime.
///
/// [podcasts] and [states] are resolved only when an empty queue needs them,
/// so the app does not open its stores for a feature that may not run.
///
/// With the queue empty and "When the queue runs out, continue with the
/// podcast" on (D9), the next episode of the same subscribed podcast plays
/// instead: see [_nextOfPodcast]. It applies only inside the rules above (so
/// never with autoplay off or after an end-of-episode sleep timer), the queue
/// always goes first, and it stops after the newest episode. Otherwise an
/// empty queue stops playback as it is. An episode that is replaced by another
/// one is never put into the queue.
///
/// [previous] is the one implementation of "Previous" like a music player,
/// used by every previous-episode control. See there for where "the item
/// played before" comes from.
class QueueAdvancer {
  QueueAdvancer({
    required this._player,
    required this._queue,
    required this._settings,
    required this._sleepTimer,
    required this._podcasts,
    required this._states,
    this._history,
    this._holdPosition,
  }) {
    _playerSub = _player.states.listen(_onPlayer);
    _queueSub = _queue.watch().listen(
      (entries) => _setHasNext(entries.isNotEmpty),
      onError: (Object _) {},
    );
  }

  final EpisodePlayer _player;
  final QueueRepository _queue;
  final PlaybackSettingsRepository _settings;
  final SleepTimer _sleepTimer;
  final PodcastRepository Function() _podcasts;
  final EpisodeStateRepository Function() _states;
  final HistoryRepository Function()? _history;
  final void Function(Uri feedUrl, String guid, Duration position)?
  _holdPosition;
  late final StreamSubscription<PlaybackState> _playerSub;
  late final StreamSubscription<List<QueueEntry>> _queueSub;
  final _hasNextChanges = StreamController<bool>.broadcast();

  var _hasNext = false;
  var _disposed = false;

  /// The load whose completion was already handled.
  int? _handledLoadId;

  /// What was playing before each switch of this session, oldest first: the
  /// item that a Next, an auto-advance or a user pick left behind (see
  /// [previous]).
  final _stack = <_Played>[];

  /// The item loaded now (null with nothing loaded), to name what a switch
  /// leaves behind.
  _Played? _tracked;

  /// The item [previous] is loading: its arrival is a step back, not a switch
  /// that leaves the current item on the stack.
  _Played? _backTo;

  /// True until the session has switched items or asked the history: only
  /// then may [previous] read the persisted history.
  var _cold = true;
  var _previousBusy = false;

  /// Whether the queue has an episode to play next.
  bool get hasNext => _hasNext;

  /// Every change of [hasNext], after it is updated.
  Stream<bool> get hasNextChanges => _hasNextChanges.stream;

  void _setHasNext(bool value) {
    if (_disposed || value == _hasNext) return;
    _hasNext = value;
    _hasNextChanges.add(value);
  }

  void _track(PlaybackState s) {
    final episode = s.episode;
    final podcast = s.podcast;
    if (episode == null || podcast == null) {
      _tracked = null;
      return;
    }
    final now = _Played(podcast, episode, s.station);
    final before = _tracked;
    _tracked = now;
    if (before == null || before.sameItem(now)) return;
    final back = _backTo;
    _backTo = null;
    if (back != null && back.sameItem(now)) return;
    _stack.add(before);
    if (_stack.length > _previousStackLimit) _stack.removeAt(0);
    _cold = false;
  }

  void _onPlayer(PlaybackState s) {
    if (!_disposed) _track(s);
    // A station never completes (it reconnects), and no completion of it
    // would advance the queue.
    if (_disposed ||
        s.live ||
        !s.completed ||
        s.error != null ||
        s.episode == null) {
      return;
    }
    if (s.loadId == _handledLoadId) return;
    _handledLoadId = s.loadId;
    unawaited(_advance(s.loadId));
  }

  Future<void> _advance(int loadId) async {
    try {
      final settings = await _currentSettings();
      if (_disposed || !settings.autoplayQueue) return;
      final stopsHere =
          _sleepTimer.state is SleepTimerEndOfEpisode ||
          _sleepTimer.firedAtEndOfEpisode(loadId);
      if (stopsHere || _player.state.loadId != loadId) return;
      if (await playNext()) return;
      // Empty queue (or a stale dequeue, which the load check below catches).
      if (!settings.continueWithPodcast ||
          _disposed ||
          _player.state.loadId != loadId) {
        return;
      }
      final finished = _player.state;
      final podcast = finished.podcast;
      final episode = finished.episode;
      if (podcast == null || episode == null) return;
      final next = await _nextOfPodcast(podcast, episode);
      if (next == null || _disposed || _player.state.loadId != loadId) return;
      await _player.play(next.$1, next.$2);
    } catch (_) {
      // Playback has ended anyway; a failing queue just means no advance.
    }
  }

  /// The episode after [finished] in publication order (oldest to newest by
  /// `publishedAt`) that is not played, from the stored podcast; null when
  /// there is none, when the podcast is not subscribed (or no longer lists
  /// [finished]) or when the stored data cannot be read. Archived episodes
  /// (S24) are skipped like played ones.
  ///
  /// Undated episodes sort before the dated ones, and episodes with the same
  /// date or none follow the reverse of their feed position (feeds list the
  /// newest first), so the order is total and stable. An episode with a saved
  /// position but not played (in progress) counts as unplayed.
  Future<(Podcast, Episode)?> _nextOfPodcast(
    Podcast podcast,
    Episode finished,
  ) async {
    final key = normalizeFeedUrl(podcast.feedUrl);
    final subscriptions = await _podcasts().watchSubscriptions().first;
    Podcast? stored;
    for (final p in subscriptions) {
      if (normalizeFeedUrl(p.feedUrl) == key) stored = p;
    }
    if (stored == null) return null;
    final states = await _states().watchPodcast(stored.feedUrl).first;
    final next = nextEpisodeOfPodcast(stored.episodes, finished, states);
    return next == null ? null : (stored, next);
  }

  Future<PlaybackSettings> _currentSettings() async {
    try {
      return await _settings.watch().first;
    } catch (_) {
      return const PlaybackSettings();
    }
  }

  /// Plays the first queued episode now and removes it from the queue.
  /// Returns false, changing nothing, when the queue is empty.
  ///
  /// If another episode starts (or the advancer is disposed) while the queue is
  /// being read, the dequeued episode does not replace it: it is put back first
  /// in the queue (best effort) and false is returned.
  Future<bool> playNext() async {
    final loadId = _player.state.loadId;
    final entry = await _queue.takeFirst();
    if (entry == null) return false;
    if (_disposed || _player.state.loadId != loadId) {
      try {
        await _queue.playNext(entry.podcast, entry.episode);
      } catch (_) {
        // The queue is out of reach; the episode is lost from it, not played.
      }
      return false;
    }
    await _player.play(entry.podcast, entry.episode);
    return true;
  }

  /// "Previous" like a music player (previous-episode S2 to S4).
  ///
  /// From [previousRestartThreshold] into the current item it restarts it (the
  /// old behaviour). Under it, it plays the item that was playing before, the
  /// player resumes it at its saved position (from the start when it was
  /// finished) and the current episode goes first in the queue, so Next
  /// returns to it. A station before is played live; a station playing now has
  /// nothing to go back from (no position), so nothing happens, as before.
  /// With nothing before, it restarts. A second press while the first is
  /// still working is ignored.
  ///
  /// "The item played before" is the session's own stack ([_stack]): every
  /// switch (Next, auto-advance, a pick in the app or the car) pushes what it
  /// left, going back pops it, so repeated presses walk back. The persisted
  /// history is not that: it only records listens of 30 s or more and a skipped
  /// episode may be missing, and it has no order of switches. It is read only
  /// when the session has not switched yet (cold start) and then once, for the
  /// newest entry that is not the current item; afterwards an empty stack
  /// restarts, so two history entries cannot send the user back and forth.
  Future<void> previous() async {
    if (_previousBusy || _disposed) return;
    final state = _player.state;
    final podcast = state.podcast;
    final episode = state.episode;
    if (podcast == null || episode == null || state.live) return;
    if (state.position >= previousRestartThreshold) {
      // The restart must not cost the saved position until the user really
      // listens from the start: the tracker keeps it for a while.
      _holdPosition?.call(podcast.feedUrl, episode.guid, state.position);
      await _player.seek(Duration.zero);
      return;
    }
    _previousBusy = true;
    try {
      final current = _Played(podcast, episode, null);
      var target = _stackTop(current);
      final fromStack = target != null;
      if (!fromStack && _cold) target = await _historyBefore(current);
      if (_disposed || _player.state.loadId != state.loadId) return;
      if (target == null) {
        await _player.seek(Duration.zero);
        return;
      }
      if (fromStack) {
        // Drops the target and anything above it equal to the current item.
        _stack.removeRange(
          _stack.lastIndexWhere(target.sameItem),
          _stack.length,
        );
      }
      try {
        await _queue.playNext(podcast, episode);
        if (target.station == null) {
          await _queue.remove(target.podcast, target.episode);
        }
      } catch (_) {
        // Going back matters more than the queue write.
      }
      _backTo = target;
      try {
        final station = target.station;
        if (station != null) {
          await _player.playStation(station);
        } else {
          await _player.play(target.podcast, target.episode);
        }
      } catch (_) {
        _backTo = null;
        rethrow;
      }
    } finally {
      _previousBusy = false;
    }
  }

  /// The newest stack item that is not [current], or null.
  _Played? _stackTop(_Played current) {
    for (var i = _stack.length - 1; i >= 0; i--) {
      if (!_stack[i].sameItem(current)) return _stack[i];
    }
    return null;
  }

  /// The newest history entry that is not [current]; null when there is none
  /// or the history cannot be read. Uses up the cold start either way.
  Future<_Played?> _historyBefore(_Played current) async {
    final source = _history;
    if (source == null) return null;
    _cold = false;
    try {
      final entries = await source().watch().first;
      for (final e in entries) {
        final item = _Played(e.podcast, e.episode, null);
        if (!item.sameItem(current)) return item;
      }
    } catch (_) {
      // No history to go back to: the caller restarts.
    }
    return null;
  }

  bool _isCurrent(Podcast podcast, Episode episode) {
    final state = _player.state;
    final current = state.episode;
    final currentPodcast = state.podcast;
    return current != null &&
        currentPodcast != null &&
        current.guid == episode.guid &&
        normalizeFeedUrl(currentPodcast.feedUrl) ==
            normalizeFeedUrl(podcast.feedUrl);
  }

  /// Puts [episode] first in the queue. The episode that plays now is not
  /// queued (S3): returns false and changes nothing.
  Future<bool> queueNext(Podcast podcast, Episode episode) async {
    if (_isCurrent(podcast, episode)) return false;
    await _queue.playNext(podcast, episode);
    return true;
  }

  /// Puts [episode] last in the queue; false for the episode that plays now.
  Future<bool> queueLast(Podcast podcast, Episode episode) async {
    if (_isCurrent(podcast, episode)) return false;
    await _queue.addLast(podcast, episode);
    return true;
  }

  /// Plays [episode] now. If it was queued it leaves the queue; the episode
  /// it interrupts is not queued. Playback starts even if the queue cannot
  /// be written. With [exactStart] the player starts exactly at the saved
  /// position (see [EpisodePlayer.play]). [cancelled] is asked once the queue
  /// write is done, right before the player starts: when it says true (a
  /// later command arrived meanwhile) nothing starts.
  Future<void> playNow(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
    bool Function()? cancelled,
  }) async {
    try {
      await _queue.remove(podcast, episode);
    } catch (_) {
      // Not worth blocking playback.
    }
    if (cancelled?.call() ?? false) return;
    await _player.play(podcast, episode, exactStart: exactStart);
  }

  /// Plays [episode] now, starting at [position] (a time link of the notes).
  /// The player starts where the saved state says, so the position is saved
  /// first; a played episode is marked unplayed first, or the player would
  /// start it at zero. If the state cannot be written the episode still plays
  /// (from where it was).
  Future<void> playFrom(
    Podcast podcast,
    Episode episode,
    Duration position,
  ) async {
    try {
      final states = _states();
      final saved = await states.get(podcast.feedUrl, episode.guid);
      if (saved.played) {
        await states.markUnplayed(podcast.feedUrl, episode.guid);
      }
      await states.savePosition(podcast.feedUrl, episode.guid, position);
    } catch (_) {
      // Not worth blocking playback.
    }
    await playNow(podcast, episode, exactStart: true);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _playerSub.cancel();
    await _queueSub.cancel();
    await _hasNextChanges.close();
  }
}
