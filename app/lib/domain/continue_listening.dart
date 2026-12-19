/// The "Continue listening" row of the library (S24).
library;

import 'episode_state_repository.dart';
import 'local_files.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// At most this many episodes are offered.
const continueListeningLimit = 10;

/// A started episode with its podcast and where the listener left it.
class ContinueItem {
  const ContinueItem(this.podcast, this.episode, this.position);

  final Podcast podcast;
  final Episode episode;
  final Duration position;
}

/// The episodes to continue: [started] (already ordered, most recently
/// played first, and free of played and archived ones) kept in that order,
/// limited to those of [subscriptions] that still list them and to the
/// [localFiles] of My files that are still stored (S7 of I42), at most
/// [continueListeningLimit].
List<ContinueItem> continueListening(
  List<StartedEpisode> started,
  List<Podcast> subscriptions, {
  List<LocalFile> localFiles = const [],
}) {
  final byFeed = {
    for (final p in subscriptions) normalizeFeedUrl(p.feedUrl): p,
  };
  final files = {for (final f in localFiles) f.id: f};
  final items = <ContinueItem>[];
  for (final s in started) {
    if (isLocalFeedUrl(s.ref.feedUrl)) {
      final file = files[s.ref.guid];
      if (file != null) {
        items.add(ContinueItem(file.podcast, file.episode, s.position));
      }
      if (items.length == continueListeningLimit) break;
      continue;
    }
    final podcast = byFeed[normalizeFeedUrl(s.ref.feedUrl)];
    if (podcast == null) continue;
    for (final episode in podcast.episodes) {
      if (episode.guid == s.ref.guid) {
        items.add(ContinueItem(podcast, episode, s.position));
        break;
      }
    }
    if (items.length == continueListeningLimit) break;
  }
  return items;
}
