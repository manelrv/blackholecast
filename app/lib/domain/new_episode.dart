/// The "new episode" dot of the library grid (S4) and the "New episodes"
/// block of Home.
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

/// How many episodes of [podcast] are new at [now] (the number on a folder
/// card): published at most [newEpisodeWindow] ago (episodes without a date
/// are ignored) and not played, not started and not archived. Unlike
/// [hasNewEpisode], every such episode counts, not only the newest.
int newEpisodeCount(
  Podcast podcast,
  Map<String, EpisodeState> states,
  DateTime now,
) {
  var count = 0;
  for (final e in podcast.episodes) {
    final at = e.publishedAt;
    if (at == null || now.difference(at) > newEpisodeWindow) continue;
    final state = states[e.guid] ?? const EpisodeState();
    if (!state.played && state.position == Duration.zero && !state.archived) {
      count++;
    }
  }
  return count;
}

/// One row of the "New episodes" block of Home.
class NewEpisodeItem {
  const NewEpisodeItem(this.podcast, this.episode);

  final Podcast podcast;
  final Episode episode;
}

/// Every new episode of [podcasts] at [now] (the same rule as
/// [newEpisodeCount]: published at most [newEpisodeWindow] ago, not played,
/// not started, not archived), newest first. [states] are the episode states
/// of every podcast; an episode without an entry is untouched.
List<NewEpisodeItem> newEpisodes(
  List<Podcast> podcasts,
  Map<EpisodeRef, EpisodeState> states,
  DateTime now,
) {
  final items = <NewEpisodeItem>[];
  for (final podcast in podcasts) {
    for (final e in podcast.episodes) {
      final at = e.publishedAt;
      if (at == null || now.difference(at) > newEpisodeWindow) continue;
      final state =
          states[EpisodeRef(podcast.feedUrl, e.guid)] ?? const EpisodeState();
      if (!state.played && state.position == Duration.zero && !state.archived) {
        items.add(NewEpisodeItem(podcast, e));
      }
    }
  }
  // Newest first; equal times keep the podcast order (List.sort is not
  // stable, so the original index breaks ties).
  final order = {for (final (i, item) in items.indexed) item: i};
  items.sort((a, b) {
    final byTime = b.episode.publishedAt!.compareTo(a.episode.publishedAt!);
    return byTime != 0 ? byTime : order[a]!.compareTo(order[b]!);
  });
  return items;
}

/// The day group of a new episode on Home.
enum NewEpisodeDay { today, yesterday, earlier }

/// The local calendar day of [publishedAt] against [now]: a time after now (a
/// feed with a future date) counts as today.
NewEpisodeDay newEpisodeDay(DateTime publishedAt, DateTime now) {
  final local = publishedAt.toLocal();
  final nowLocal = now.toLocal();
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
  if (!day.isBefore(today)) return NewEpisodeDay.today;
  // Calendar arithmetic, not minus 24 h (DST).
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  if (!day.isBefore(yesterday)) return NewEpisodeDay.yesterday;
  return NewEpisodeDay.earlier;
}

/// A remaining time split for display: whole [hours] and [minutes] 0..59,
/// rounded down; both zero means less than a minute.
({int hours, int minutes}) remainingParts(Duration left) {
  final total = left.isNegative ? 0 : left.inMinutes;
  return (hours: total ~/ 60, minutes: total % 60);
}
