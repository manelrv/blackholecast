/// The last radio station played, for the open-ready-to-resume mini player
/// (D49, S4.8 of `odd/tasks/live-radio.md`).
library;

import 'episode_player.dart' show PlaybackState;
import 'radio_station.dart';

/// The station that played last and when it started: a snapshot of what a
/// favourite keeps, so it plays and shows although it is gone from
/// radio-browser and not a favourite. A stored one means a station was the
/// last item playing: an episode that loads after it clears it.
class LastStation {
  const LastStation(this.station, this.playedAt);

  final RadioStation station;
  final DateTime playedAt;
}

/// What [LastStationObserver] found: a station started loading ([station]) or
/// an episode loaded after one (null: forget the station).
class LastStationChange {
  const LastStationChange(this.station);

  final RadioStation? station;
}

/// The rules that keep the last station played, in one place for the two
/// things that watch the player: the shell tracker (`lastStationTrackerProvider`)
/// and the audio handler, which runs without the phone UI (a station started
/// from Android Auto). Feed it every player state; it answers only for a new
/// load.
class LastStationObserver {
  LastStationObserver(PlaybackState initial) : _seen = _keyOf(initial);

  (int, String)? _seen;

  static (int, String)? _keyOf(PlaybackState s) {
    final episode = s.episode;
    return episode == null
        ? null
        : (s.loadId, '${s.live}:${s.podcast?.feedUrl}:${episode.guid}');
  }

  /// The change [state] makes, null when it is not a new load.
  LastStationChange? observe(PlaybackState state) {
    final key = _keyOf(state);
    if (key == null || key == _seen) return null;
    final previous = _seen;
    _seen = key;
    // An automatic podcast reconnect reloads the same episode under a new
    // loadId, with waitingForNetwork set (a user load never sets it): not a
    // new load, so nothing is recorded.
    if (state.waitingForNetwork &&
        state.station == null &&
        previous != null &&
        previous.$2 == key.$2) {
      return null;
    }
    return LastStationChange(state.station);
  }
}
