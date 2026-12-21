import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart' show FeedFetchException;
import '../../domain/feed_fetch_result.dart' show FeedUpdated;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/radio_station.dart';
import '../../domain/search_repository.dart';
import '../../domain/share_link.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../../state/share.dart';
import '../episode/episode_detail_screen.dart';
import '../player/player_screen.dart';
import '../podcast/podcast_preview_screen.dart';
import '../podcast/podcast_screen.dart';
import '../shell/shell_open.dart';

/// How long the "Play from 12:30" offer stays on screen.
const sharePlayOfferDuration = Duration(seconds: 15);

/// Opens what a share link points to (S8 of `odd/tasks/share-links.md`):
/// an episode's detail (the podcast's preview first when it is not followed,
/// so it can be followed from there), a podcast's page or preview, or a
/// radio station playing in the player. An episode link with a minute offers
/// "Play from 12:30" and never starts on its own. An unknown code, a server
/// that cannot be reached or an episode the feed no longer has is a message.
Future<void> openShareLink(
  BuildContext context,
  WidgetRef ref,
  ShareLink link,
) async {
  final l10n = AppLocalizations.of(context);
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  final resolution = await resolveShareLink(ref.read(shareApiProvider), link);
  if (!context.mounted) return;
  switch (resolution) {
    case ShareUnavailable(:final reason):
      say(
        reason == ShareFailure.notFound
            ? l10n.incomingShareNotFound
            : l10n.incomingShareFailed,
      );
    case ShareOpenPodcast(:final item):
      _openPodcast(ref, navigator, item);
    case ShareOpenRadio(:final item):
      final station = await _station(ref, item.stationId!);
      if (!context.mounted) return;
      switch (station) {
        case _Found(:final station):
          ref.read(stationTapProvider)(station);
          unawaited(
            navigator.push<void>(
              MaterialPageRoute(builder: (_) => const PlayerScreen()),
            ),
          );
        case _Missing():
          say(l10n.incomingShareNotFound);
        case _Failed():
          say(l10n.incomingShareFailed);
      }
    case ShareOpenEpisode(:final item, :final startAt):
      final opened = await _openEpisode(ref, navigator, item);
      if (!context.mounted) return;
      if (opened == null) {
        say(l10n.incomingShareEpisodeMissing);
        return;
      }
      if (startAt != null) {
        final time = formatDuration(startAt);
        final play = ref.read(playMomentProvider);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(l10n.incomingShareStartsAt(time)),
              duration: sharePlayOfferDuration,
              action: SnackBarAction(
                label: l10n.incomingSharePlayFrom(time),
                onPressed: () => play(opened.$1, opened.$2, startAt),
              ),
            ),
          );
      }
  }
}

Podcast? _followed(WidgetRef ref, Uri feedUrl) {
  final feed = normalizeFeedUrl(feedUrl);
  for (final p in ref.read(subscriptionsProvider).value ?? const <Podcast>[]) {
    if (normalizeFeedUrl(p.feedUrl) == feed) return p;
  }
  return null;
}

/// The podcast page when it is followed, else the preview (a search result's
/// flow: the feed is read without subscribing, and Follow is there).
void _openPodcast(WidgetRef ref, NavigatorState navigator, SharedItem item) {
  final feedUrl = item.feedUrl!;
  final followed = _followed(ref, feedUrl);
  _show(
    ref,
    navigator,
    (_) => followed != null
        ? PodcastScreen(podcast: followed)
        : PodcastPreviewScreen(
            result: SearchResult(
              feedUrl: feedUrl,
              title: item.podcastTitle ?? item.title,
              source: SearchSource.server,
              imageUrl: item.imageUrl,
            ),
          ),
  );
}

/// Puts a screen on top: in the desktop shell, on the destination on screen
/// (the sidebar and the other chrome stay, and back works like anywhere in
/// the shell); on a phone, over the whole app.
void _show(WidgetRef ref, NavigatorState navigator, WidgetBuilder builder) {
  if (ref.read(platformServicesProvider).desktopWindow) {
    ref.read(shellOpenProvider.notifier).open(ShellOpenTab.current, builder);
  } else {
    unawaited(navigator.push<void>(MaterialPageRoute(builder: builder)));
  }
}

/// Opens the episode of [item] and returns the podcast and episode it is of;
/// null when the feed has no such episode (the podcast opens instead).
Future<(Podcast, Episode)?> _openEpisode(
  WidgetRef ref,
  NavigatorState navigator,
  SharedItem item,
) async {
  final feedUrl = item.feedUrl!;
  final guid = item.episodeGuid!;
  var podcast = _followed(ref, feedUrl);
  Episode? episode = _episodeOf(podcast, guid);
  if (podcast == null || episode == null) {
    // Not stored on this device: read the feed, without subscribing.
    Podcast? fetched;
    try {
      final result = await ref.read(feedFetcherProvider).fetch(feedUrl);
      if (result is FeedUpdated) fetched = result.podcast;
    } on FeedFetchException {
      // The preview below shows its own error.
    }
    episode = _episodeOf(fetched, guid);
    podcast ??= fetched;
    if (episode == null || podcast == null) {
      _openPodcast(ref, navigator, item);
      return null;
    }
  }
  final shown = podcast;
  if (_followed(ref, feedUrl) == null) {
    // The preview underneath: back from the episode lands where it can be
    // followed.
    _openPodcast(ref, navigator, item);
  }
  final shownEpisode = episode;
  _show(
    ref,
    navigator,
    (_) => EpisodeDetailScreen(podcast: shown, episode: shownEpisode),
  );
  return (shown, shownEpisode);
}

Episode? _episodeOf(Podcast? podcast, String guid) {
  if (podcast == null) return null;
  for (final e in podcast.episodes) {
    if (e.guid == guid) return e;
  }
  return null;
}

sealed class _StationOutcome {}

class _Found extends _StationOutcome {
  _Found(this.station);
  final RadioStation station;
}

class _Missing extends _StationOutcome {}

class _Failed extends _StationOutcome {}

Future<_StationOutcome> _station(WidgetRef ref, String id) async {
  try {
    final station = await ref.read(radioApiProvider).station(id);
    return station == null ? _Missing() : _Found(station);
  } on SearchException {
    return _Failed();
  }
}
