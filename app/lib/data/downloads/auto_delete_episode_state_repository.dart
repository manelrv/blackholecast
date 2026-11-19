import '../../domain/download_manager.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/playback_settings.dart';

/// An [EpisodeStateRepository] that deletes an episode's download when the
/// episode is marked played and "Delete downloads after listening" is on
/// (S7).
///
/// Wrapping the repository covers every caller of `markPlayed`: the progress
/// tracker when an episode plays to its end, and any manual "mark as played".
/// The episode is marked first; a failing delete never fails the mark, and a
/// failing mark deletes nothing.
class AutoDeleteEpisodeStateRepository implements EpisodeStateRepository {
  AutoDeleteEpisodeStateRepository(
    this._inner,
    this._downloads,
    this._settings,
  );

  final EpisodeStateRepository _inner;
  final DownloadManager _downloads;
  final PlaybackSettingsRepository _settings;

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
      if ((await _settings.watch().first).deleteAfterPlayed) {
        await _downloads.delete(feedUrl, guid);
      }
    } catch (_) {
      // Best effort: the user can delete the download by hand.
    }
  }
}
