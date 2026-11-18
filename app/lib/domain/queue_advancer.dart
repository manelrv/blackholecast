/// Moves playback through the Up Next queue (S6, S7).
///
/// Pure Dart: it only talks to the [EpisodePlayer], [QueueRepository] and
/// [PlaybackSettingsRepository] interfaces and the [SleepTimer].
library;

import 'dart:async';

import 'episode_player.dart';
import 'playback_settings.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;
import 'queue_repository.dart';
import 'sleep_timer.dart';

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
/// An empty queue stops playback as it is. An episode that is replaced by
/// another one is never put into the queue.
class QueueAdvancer {
  QueueAdvancer({
    required this._player,
    required this._queue,
    required this._settings,
    required this._sleepTimer,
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
    if (_disposed || !s.completed || s.error != null || s.episode == null) {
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
      await playNext();
    } catch (_) {
      // Playback has ended anyway; a failing queue just means no advance.
    }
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
  /// be written.
  Future<void> playNow(Podcast podcast, Episode episode) async {
    try {
      await _queue.remove(podcast, episode);
    } catch (_) {
      // Not worth blocking playback.
    }
    await _player.play(podcast, episode);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _playerSub.cancel();
    await _queueSub.cancel();
    await _hasNextChanges.close();
  }
}
