/// The last radio station played, for the open-ready-to-resume mini player
/// (D49, S4.8 of `odd/tasks/live-radio.md`).
library;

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
