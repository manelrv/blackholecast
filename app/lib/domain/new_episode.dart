/// The "new episode" dot of the library grid (S4) and the "New episodes"
/// block of Home.
library;

import 'episode_list.dart';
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
  final newest = newestEpisode(podcast.episodes);
  if (newest == null) return false;
  return newestEpisodeIsNew(
    newest,
    states[newest.guid] ?? const EpisodeState(),
    now,
  );
}

/// The newest episode of [episodes] by publication time (episodes without
/// one are ignored; equal times keep the first in feed order), or null when
/// none has a date.
///
/// Memoized per list instance: the library grid asks on every cell build and
/// a podcast can have thousands of episodes. The subscriptions stream keeps
/// the list of an unchanged feed identical, so the scan runs once per change.
Episode? newestEpisode(List<Episode> episodes) {
  if (episodes.isEmpty) return null;
  final cached = _newestByList[episodes];
  if (cached != null) return cached.episode;
  Episode? newest;
  for (final e in episodes) {
    final at = e.publishedAt;
    if (at == null) continue;
    final best = newest?.publishedAt;
    if (best == null || at.isAfter(best)) newest = e;
  }
  _newestByList[episodes] = _Newest(newest);
  return newest;
}

// Wrapped because an Expando cannot hold null (no dated episode).
final _newestByList = Expando<_Newest>('newestEpisode');

class _Newest {
  const _Newest(this.episode);

  final Episode? episode;
}

/// Whether [newest] (the newest episode of a podcast, see [newestEpisode])
/// is new at [now] given its [state]: published at most [newEpisodeWindow]
/// ago and not played, not started and not archived.
bool newestEpisodeIsNew(Episode newest, EpisodeState state, DateTime now) {
  final published = newest.publishedAt;
  if (published == null || newest.loadedBack) return false;
  if (now.difference(published) > newEpisodeWindow) return false;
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
    if (at == null || e.loadedBack || now.difference(at) > newEpisodeWindow) {
      continue;
    }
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
      if (at == null || e.loadedBack || now.difference(at) > newEpisodeWindow) {
        continue;
      }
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

/// The new episodes of one podcast, newest first.
class NewEpisodeGroup {
  const NewEpisodeGroup(this.podcast, this.episodes);

  final Podcast podcast;
  final List<Episode> episodes;
}

/// [items] (newest first, as [newEpisodes] returns them) grouped by podcast
/// (by feed URL), the episodes of a group newest first. The groups are in
/// order of each podcast's latest publication, played, started and archived
/// episodes included (not of its newest new one), so a block stays in place
/// while the listener works through it; ties keep the order of the podcasts'
/// newest new episodes.
List<NewEpisodeGroup> groupNewEpisodes(List<NewEpisodeItem> items) {
  final byFeed = <String, List<Episode>>{};
  final podcasts = <String, Podcast>{};
  for (final item in items) {
    final key = item.podcast.feedUrl.toString();
    podcasts[key] = item.podcast;
    (byFeed[key] ??= []).add(item.episode);
  }
  final groups = [
    for (final e in byFeed.entries) NewEpisodeGroup(podcasts[e.key]!, e.value),
  ];
  DateTime latest(NewEpisodeGroup g) =>
      newestEpisode(g.podcast.episodes)?.publishedAt ??
      g.episodes.first.publishedAt!;
  final order = {for (final (i, g) in groups.indexed) g: i};
  groups.sort((a, b) {
    final byTime = latest(b).compareTo(latest(a));
    return byTime != 0 ? byTime : order[a]!.compareTo(order[b]!);
  });
  return groups;
}

/// The order to sort the new episodes of a block by, for [sortEpisodesBy]:
/// the podcast's effective episode order as its screen computes it
/// ([episodeSortFor], D45: its [own] order, else [globalDefault] for an
/// episodic podcast, else null, the listening order, for a serial one), except
/// that a duration order (longest, shortest) says nothing about what is new
/// and counts as newest first.
EpisodeSort? newEpisodesSort(
  PodcastType type, {
  EpisodeSort? own,
  required EpisodeSort globalDefault,
}) {
  final sort = episodeSortFor(type, own: own, globalDefault: globalDefault);
  return switch (sort) {
    EpisodeSort.longest || EpisodeSort.shortest => EpisodeSort.newest,
    _ => sort,
  };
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
