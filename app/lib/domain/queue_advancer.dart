/// Moves playback through the Up Next queue (S6, S7).
///
/// Pure Dart: it only talks to the [EpisodePlayer], [QueueRepository] and
/// [PlaybackSettingsRepository] interfaces and the [SleepTimer].
library;

import 'dart:async';

import 'episode_player.dart';
import 'episode_state_repository.dart';
import 'playback_settings.dart';
import 'podcast.dart';
import 'podcast_repository.dart';
import 'queue_repository.dart';
import 'sleep_timer.dart';
import 'up_next.dart';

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
class QueueAdvancer {
  QueueAdvancer({
    required this._player,
    required this._queue,
    required this._settings,
    required this._sleepTimer,
    required this._podcasts,
    required this._states,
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
  late final StreamSubscription<PlaybackState> _playerSub;
  late final StreamSubscription<List<QueueEntry>> _queueSub;
  final _hasNextChanges = StreamController<bool>.broadcast();

  var _hasNext = false;
  var _disposed = false;

  /// The load whose completion was already handled.
  int? _handledLoadId;

  /// Whether the queue has an episode to play next.
  bool get hasNext => _hasNext;

  /// Every change of [hasNext], after it is updated.
  Stream<bool> get hasNextChanges => _hasNextChanges.stream;

  void _setHasNext(bool value) {
    if (_disposed || value == _hasNext) return;
    _hasNext = value;
    _hasNextChanges.add(value);
  }

  void _onPlayer(PlaybackState s) {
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
  /// position (see [EpisodePlayer.play]).
  Future<void> playNow(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  }) async {
    try {
      await _queue.remove(podcast, episode);
    } catch (_) {
      // Not worth blocking playback.
    }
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
