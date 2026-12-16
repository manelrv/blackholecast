/// The last radio station played, for the open-ready-to-resume mini player
/// (D49, S4.8 of `odd/tasks/live-radio.md`).
library;

import 'radio_station.dart';

/// The station that played last and when it started: a snapshot of what a
/// favourite keeps, so it plays and shows although it is gone from
/// radio-browser and not a favourite.
class LastStation {
  const LastStation(this.station, this.playedAt);

  final RadioStation station;
  final DateTime playedAt;
}

/// The station the mini player offers when nothing is loaded: [last] when it
/// played after the episode D49 would offer ([episodeChangedAt], the time its
/// listening state last changed), or when there is no such episode
/// ([hasEpisode] false). An episode whose time is unknown wins: D49 stays as
/// it is unless a station is known to be newer.
RadioStation? resumeStation(
  LastStation? last, {
  required bool hasEpisode,
  DateTime? episodeChangedAt,
}) {
  if (last == null) return null;
  if (!hasEpisode) return last.station;
  if (episodeChangedAt == null) return null;
  return last.playedAt.isAfter(episodeChangedAt) ? last.station : null;
}
