import 'dart:async';

import 'download_manager.dart';
import 'episode_state_repository.dart';

/// Asks the download manager to delete an episode's download once it is
/// played (S12).
///
/// "Played" is a real change to played in [EpisodeStateRepository] (the
/// natural end of an episode through the progress tracker, or a manual mark;
/// see `playedEvents`). Manual and automatic downloads in any state are
/// covered. The service only declares the reason
/// ([DeletionReason.afterListening]) with the attempt it saw: the manager
/// decides in one transaction (the "Delete downloads after listening" setting
/// is on and the episode is played, same attempt), keeps the deletion pending
/// while the player holds the episode and decides again when it is released.
/// Marking an episode unplayed never downloads anything.
class DeleteAfterListening {
  DeleteAfterListening({
    required EpisodeStateRepository states,
    required this._downloads,
  }) {
    _sub = states.playedEvents.listen(
      (event) => _enqueue(() => _onPlayed(event)),
    );
  }

  final DownloadManager _downloads;
  late final StreamSubscription<EpisodeRef> _sub;
  Future<void> _tail = Future.value();
  var _disposed = false;

  /// Completes when every event heard so far was handed to the manager (for
  /// tests).
  Future<void> get idle async {
    while (true) {
      final tail = _tail;
      await tail;
      if (identical(tail, _tail)) return;
    }
  }

  /// One event at a time; a failure is dropped so the next one still runs.
  void _enqueue(Future<void> Function() change) {
    if (_disposed) return;
    _tail = _tail.then((_) => change()).catchError((Object _) {});
  }

  Future<void> _onPlayed(EpisodeRef played) async {
    final download = await _downloads.get(played.feedUrl, played.guid);
    if (download == null) return;
    await _downloads.deleteAutomatically(
      played.feedUrl,
      played.guid,
      attemptId: download.attemptId,
      reason: DeletionReason.afterListening,
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    await _sub.cancel();
  }
}
