import 'dart:async';

import '../../domain/download_manager.dart';
import '../../domain/episode_player.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast_repository.dart';

/// Asks the download manager to sweep played downloads (S7) when something
/// changes that may free a download for deletion: the player moves to another
/// episode or has nothing loaded, or "Delete downloads after listening" is
/// switched on. (Marking an episode played triggers it through
/// `AutoDeleteEpisodeStateRepository`, and the manager sweeps at start-up.)
/// The manager decides what to delete.
class PlayedDownloadSweeper {
  PlayedDownloadSweeper(
    this._downloads,
    EpisodePlayer player,
    PlaybackSettingsRepository settings,
  ) {
    _episode = _keyOf(player.state);
    _playerSub = player.states.listen(_onPlayerState);
    _settingsSub = settings
        .watch()
        .map((s) => s.deleteAfterPlayed)
        .distinct()
        .listen(_onSetting);
  }

  final DownloadManager _downloads;
  late final StreamSubscription<PlaybackState> _playerSub;
  late final StreamSubscription<bool> _settingsSub;
  (Uri, String)? _episode;
  bool? _deleteAfterPlayed;

  static (Uri, String)? _keyOf(PlaybackState state) {
    final podcast = state.podcast;
    final episode = state.episode;
    if (podcast == null || episode == null) return null;
    return (normalizeFeedUrl(podcast.feedUrl), episode.guid);
  }

  void _trigger() =>
      unawaited(_downloads.sweepPlayedDownloads().catchError((Object _) {}));

  void _onPlayerState(PlaybackState state) {
    final key = _keyOf(state);
    if (key == _episode) return;
    _episode = key;
    _trigger();
  }

  void _onSetting(bool on) {
    final before = _deleteAfterPlayed;
    _deleteAfterPlayed = on;
    if (on && before == false) _trigger();
  }

  Future<void> dispose() async {
    await _playerSub.cancel();
    await _settingsSub.cancel();
  }
}
