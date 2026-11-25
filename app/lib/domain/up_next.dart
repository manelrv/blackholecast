/// Pure logic of the Up Next screen (S6): the total time left of the queue
/// and the episode that plays once the queue is over.
library;

import 'episode_order.dart';
import 'episode_state_repository.dart';
import 'podcast.dart';

/// Time left of one episode: the length minus the saved position once started
/// (and not played), else the whole length. Null when the length is unknown.
Duration? episodeTimeLeft(Episode episode, EpisodeState state) {
  final duration = episode.duration;
  if (duration == null || duration <= Duration.zero) return null;
  final started = !state.played && state.position > Duration.zero;
  final left = started ? duration - state.position : duration;
  return left.isNegative ? Duration.zero : left;
}

/// The total time left of the queued [items] (an episode with its state):
/// [total] adds the known lengths and [unknown] counts the episodes whose
/// length is not known (they add nothing, so the total is a lower bound).
({Duration total, int unknown}) queueTimeLeft(
  Iterable<(Episode, EpisodeState)> items,
) {
  var total = Duration.zero;
  var unknown = 0;
  for (final (episode, state) in items) {
    final left = episodeTimeLeft(episode, state);
    if (left == null) {
      unknown++;
    } else {
      total += left;
    }
  }
  return (total: total, unknown: unknown);
}

/// The episode after [finished] in publication order (oldest to newest by
/// `publishedAt`, see [publicationOrder]) that is neither played nor
/// archived, among [episodes] of its podcast; null when [finished] is not
/// listed or nothing follows it. An episode with a saved position that is not
/// played counts as unplayed. This is the rule of "continue with the podcast"
/// (D9) that `QueueAdvancer` plays.
Episode? nextEpisodeOfPodcast(
  Iterable<Episode> episodes,
  Episode finished,
  Map<String, EpisodeState> states,
) {
  final ordered = publicationOrder(episodes);
  final at = ordered.indexWhere((e) => e.guid == finished.guid);
  if (at < 0) return null;
  for (final e in ordered.skip(at + 1)) {
    final state = states[e.guid];
    if (!(state?.played ?? false) && !(state?.archived ?? false)) return e;
  }
  return null;
}

/// What plays once the queue ends when "continue with the podcast"
/// ([continueWithPodcast]) is on: the next episode of [stored] (the stored
/// podcast with its episodes) after [last], the last queued episode, with that
/// podcast. Null when the setting is off, the podcast is not stored or nothing
/// follows. Whether queue playback is on at all ("play next in queue
/// automatically") is the caller's gate, as it is the advancer's.
({Podcast podcast, Episode episode})? thenAfterQueue({
  required bool continueWithPodcast,
  required Podcast? stored,
  required Episode last,
  required Map<String, EpisodeState> states,
}) {
  if (!continueWithPodcast || stored == null) return null;
  final next = nextEpisodeOfPodcast(stored.episodes, last, states);
  return next == null ? null : (podcast: stored, episode: next);
}
