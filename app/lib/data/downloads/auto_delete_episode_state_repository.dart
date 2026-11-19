import '../../domain/download_manager.dart';
import '../../domain/episode_state_repository.dart';

/// An [EpisodeStateRepository] that asks the download manager to sweep played
/// downloads after an episode is marked played (S7).
///
/// Wrapping the repository covers every caller of `markPlayed`: the progress
/// tracker when an episode plays to its end, and any manual "mark as played".
/// The episode is marked first; the sweep decides what is deleted (see
/// `DownloadManager.sweepPlayedDownloads`). A failing sweep never fails the
/// mark, and a failing mark sweeps nothing.
class AutoDeleteEpisodeStateRepository implements EpisodeStateRepository {
  AutoDeleteEpisodeStateRepository(this._inner, this._downloads);

  final EpisodeStateRepository _inner;
  final DownloadManager _downloads;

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
      await _downloads.sweepPlayedDownloads();
    } catch (_) {
      // Best effort: the next trigger (or start-up) sweeps again.
    }
  }
}
