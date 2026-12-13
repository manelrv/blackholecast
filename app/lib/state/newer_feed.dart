import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/feed/feed_fetcher.dart';
import '../data/search/feed_choice.dart';
import '../domain/episode_state_repository.dart';
import '../domain/feed_discovery.dart';
import '../domain/feed_move.dart';
import '../domain/folder.dart';
import '../domain/new_episode.dart';
import '../domain/podcast.dart';
import '../domain/podcast_download_settings.dart';
import '../domain/podcast_playback_settings.dart';
import '../domain/podcast_repository.dart';
import '../domain/search_repository.dart';
import 'providers.dart';

/// Another feed of a followed show that still publishes, and the date of its
/// newest episode (D47).
class NewerFeed {
  const NewerFeed(this.feedUrl, this.newest);

  final Uri feedUrl;
  final DateTime newest;
}

/// The newer feed of the followed feed [feedUrl], or null (S1 of
/// `odd/tasks/abandoned-feed-notice.md`). Only a feed whose [newest] episode
/// is more than 6 months old is looked up, and never an iVoox feed (D44 has
/// its own notice). The directories are searched by [title]; results of the
/// same show ([sameShow] with [author]) other than [feedUrl] are fetched and
/// the newest one is offered when it is not abandoned too. A failed search
/// or fetch gives null.
Future<NewerFeed?> findNewerFeed({
  required SearchRepository search,
  required FeedFetcher fetcher,
  required Uri feedUrl,
  required String title,
  required String? author,
  required DateTime? newest,
  required DateTime now,
}) async {
  if (!isAbandoned(newest, now)) return null;
  if (FeedDiscovery.ivooxPodcastId(feedUrl) != null) return null;
  final List<SearchResult> results;
  try {
    results = await search.search(title);
  } on SearchException {
    return null;
  }
  final followed = normalizeFeedUrl(feedUrl);
  final candidates = <Uri>[];
  final seen = <Uri>{followed};
  for (final r in results) {
    if (!sameShow(title, author, r.title, r.author)) continue;
    for (final url in r.candidateFeedUrls) {
      if (seen.add(normalizeFeedUrl(url))) candidates.add(url);
    }
  }
  if (candidates.isEmpty) return null;
  final ChosenFeed chosen;
  try {
    chosen = await chooseFeed(
      fetcher,
      SearchResult(
        feedUrl: candidates.first,
        title: title,
        source: SearchSource.server,
        alternateFeedUrls: candidates.skip(1).toList(),
      ),
    );
  } on FeedFetchException {
    return null;
  }
  final latest = newestEpisode(chosen.podcast.episodes)?.publishedAt;
  if (latest == null || isAbandoned(latest, now)) return null;
  if (newest != null && !latest.isAfter(newest)) return null;
  return NewerFeed(chosen.feedUrl, latest);
}

/// What [newerFeedProvider] looks up: a followed podcast's normalized feed
/// URL, title, author and the date of its newest stored episode.
typedef NewerFeedQuery = ({
  Uri feedUrl,
  String title,
  String? author,
  DateTime? newest,
});

/// [findNewerFeed] for a followed podcast, asked when its screen opens and
/// kept for the session (not auto-disposed), so a podcast is checked once and
/// a failure shows nothing until the next launch. Never notifies (S3).
final newerFeedProvider = FutureProvider.family<NewerFeed?, NewerFeedQuery>(
  (ref, query) => findNewerFeed(
    search: ref.read(searchRepositoryProvider),
    fetcher: ref.read(feedFetcherProvider),
    feedUrl: query.feedUrl,
    title: query.title,
    author: query.author,
    newest: query.newest,
    now: DateTime.now(),
  ),
);

/// "Switch to the new feed" (S4): follows the new feed and copies to it what
/// the listener had on the old one, through the same synced writes as the
/// listener's own changes, so other devices get it with no new sync data.
/// Nothing of the old feed is changed or deleted.
class FeedSwitcher {
  const FeedSwitcher({
    required this.podcasts,
    required this.states,
    required this.playback,
    required this.downloads,
    required this.folders,
  });

  final PodcastRepository podcasts;
  final EpisodeStateRepository states;
  final PodcastPlaybackSettingsRepository playback;
  final PodcastDownloadSettingsRepository downloads;
  final FolderRepository folders;

  /// Follows [feedUrl] and returns it. Then, for each episode of [old] that
  /// [matchEpisodes] finds in it, copies the played flag, `playedAt` and
  /// position when the old one is played or started and no state row exists for the new
  /// one yet, checked in the write's own transaction. Copies the podcast's playback settings and episode order,
  /// its download settings and its folder where they differ from what the
  /// new feed has. A folder that no longer exists is skipped. A failed
  /// follow throws and writes nothing, and so does [feedUrl] being the same
  /// feed as [old] ([ArgumentError]).
  Future<Podcast> switchTo(Podcast old, Uri feedUrl) async {
    if (normalizeFeedUrl(old.feedUrl) == normalizeFeedUrl(feedUrl)) {
      throw ArgumentError.value(feedUrl, 'feedUrl', 'is the old feed');
    }
    final followed = await podcasts.subscribe(feedUrl);
    final to = followed.feedUrl;
    final before = await states.watchPodcast(old.feedUrl).first;
    final matches = matchEpisodes(old.episodes, followed.episodes);
    for (final MapEntry(key: from, value: guid) in matches.entries) {
      final state = before[from];
      if (state == null || !_touched(state)) continue;
      await states.restoreState(to, guid, state, onlyIfAbsent: true);
    }
    await _copyPlayback(old.feedUrl, to);
    await _copyDownloads(old.feedUrl, to);
    final memberships = await folders.watchMemberships().first;
    final folder = memberships[normalizeFeedUrl(old.feedUrl).toString()];
    if (folder != null &&
        memberships[normalizeFeedUrl(to).toString()] == null) {
      try {
        await folders.setFolder(to, folder);
      } on InvalidFolderException {
        // The folder was deleted meanwhile: the switch is done without it.
      }
    }
    return followed;
  }

  static bool _touched(EpisodeState s) =>
      s.played || s.position > Duration.zero || s.playedAt != null;

  Future<void> _copyPlayback(Uri from, Uri to) async {
    final a = await playback.watch(from).first;
    final b = await playback.watch(to).first;
    if (a.speed != b.speed) await playback.setSpeed(to, a.speed);
    if (a.skipIntroSeconds != b.skipIntroSeconds) {
      await playback.setSkipIntro(to, a.skipIntroSeconds);
    }
    if (a.skipOutroSeconds != b.skipOutroSeconds) {
      await playback.setSkipOutro(to, a.skipOutroSeconds);
    }
    if (a.trimLevel != b.trimLevel) {
      await playback.setTrimLevel(to, a.trimLevel);
    }
    if (a.voiceBoost != b.voiceBoost) {
      await playback.setVoiceBoost(to, a.voiceBoost);
    }
    if (a.skipSponsorChapters != b.skipSponsorChapters) {
      await playback.setSkipSponsorChapters(to, a.skipSponsorChapters);
    }
    if (a.autoTranscribe != b.autoTranscribe) {
      await playback.setAutoTranscribe(to, a.autoTranscribe);
    }
    if (a.episodeSort != b.episodeSort) {
      await playback.setEpisodeSort(to, a.episodeSort);
    }
  }

  Future<void> _copyDownloads(Uri from, Uri to) async {
    final a = await downloads.watch(from).first;
    final b = await downloads.watch(to).first;
    if (a.autoDownload != b.autoDownload) {
      await downloads.setAutoDownload(to, a.autoDownload);
    }
    if (a.keepLimit != b.keepLimit) {
      await downloads.setKeepLimit(to, a.keepLimit);
    }
  }
}

final feedSwitcherProvider = Provider<FeedSwitcher>(
  (ref) => FeedSwitcher(
    podcasts: ref.watch(podcastRepositoryProvider),
    states: ref.watch(episodeStateRepositoryProvider),
    playback: ref.watch(podcastPlaybackSettingsRepositoryProvider),
    downloads: ref.watch(podcastDownloadSettingsRepositoryProvider),
    folders: ref.watch(folderRepositoryProvider),
  ),
);
