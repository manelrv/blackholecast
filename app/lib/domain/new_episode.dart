/// The "new episode" dot of the library grid (S4).
library;

import 'episode_state_repository.dart';
import 'podcast.dart';

/// How recent the newest episode must be to count as new.
const newEpisodeWindow = Duration(days: 7);

/// Whether [podcast] has a new episode at [now]: its newest episode (by
/// publication time; episodes without one are ignored) was published at most
/// [newEpisodeWindow] ago and is not played, not started (no saved position)
/// and not archived. [states] are the episode states of the podcast by GUID;
/// an episode without an entry is untouched.
///
/// Only the newest episode counts: if the listener dealt with it, an older
/// one does not take its place.
bool hasNewEpisode(
  Podcast podcast,
  Map<String, EpisodeState> states,
  DateTime now,
) {
  Episode? newest;
  for (final e in podcast.episodes) {
    final at = e.publishedAt;
    if (at == null) continue;
    final best = newest?.publishedAt;
    if (best == null || at.isAfter(best)) newest = e;
  }
  final published = newest?.publishedAt;
  if (newest == null || published == null) return false;
  if (now.difference(published) > newEpisodeWindow) return false;
  final state = states[newest.guid] ?? const EpisodeState();
  return !state.played && state.position == Duration.zero && !state.archived;
}

/// A remaining time split for display: whole [hours] and [minutes] 0..59,
/// rounded down; both zero means less than a minute.
({int hours, int minutes}) remainingParts(Duration left) {
  final total = left.isNegative ? 0 : left.inMinutes;
  return (hours: total ~/ 60, minutes: total % 60);
}
