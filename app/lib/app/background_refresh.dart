import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

import '../domain/background_refresh.dart';
import '../domain/browse_tree.dart' show browseEpisodeId;
import '../domain/episode_state_repository.dart' show EpisodeRef;
import '../domain/feed_refresh.dart';
import '../domain/playback_settings.dart';
import '../domain/podcast_repository.dart';
import '../domain/smart_list_automation.dart';
import '../l10n/generated/app_localizations.dart';

/// Episodes older than this never trigger a notification (S9): a feed that
/// was added or re-published with its whole back catalogue must not notify.
const notifyWindow = Duration(days: 14);

/// What the system's background task does (S8, S9): refreshes every feed and,
/// when the user turned notifications on, posts one grouped notification for
/// the new episodes. Downloads never start here.
///
/// Never throws: the result tells the system whether the run worked. False
/// when the refresh or the notification failed, or when every feed failed
/// (typically offline).
///
/// [locale] is the device language (the background isolate has no widget
/// tree); an unsupported language reads as English.
///
/// [smartListCounts], when given, is asked (only when a notification is due,
/// with the episodes that count) how many of them entered each smart list
/// that notifies; the answer is folded into the body. It is optional extra:
/// a failure there, or an answer later than [smartListTimeout], leaves the
/// plain notification.
///
/// [archivedRefs], when given, is asked (with the episodes that would count)
/// which of them are archived (the archive table also holds what other devices
/// archived and sync applied before this run); those are left out of the
/// count, the body and the list counts. A failure there leaves the episodes
/// unfiltered. The archive read and the smart list read share one deadline:
/// together they get at most [smartListTimeout]; when the archive read used it
/// all, the list read is skipped and the plain notification is posted.
Future<bool> runBackgroundRefresh({
  required PodcastRepository repository,
  required PlaybackSettingsRepository settings,
  required NewEpisodeNotifier notifier,
  required DateTime Function() now,
  required Locale Function() locale,
  Future<List<SmartListNewCount>> Function(List<NewEpisode> recent)?
  smartListCounts,
  Duration smartListTimeout = const Duration(seconds: 5),
  Future<Set<EpisodeRef>> Function(List<NewEpisode> recent)? archivedRefs,
}) async {
  try {
    final summary = await repository.refreshAll();
    final notify = (await settings.watch().first).notifyNewEpisodes;
    if (notify) {
      final clock = Stopwatch()..start();
      var recent = _recent(summary.newEpisodes, now());
      if (recent.isNotEmpty && archivedRefs != null) {
        recent = await _withoutArchived(recent, archivedRefs, smartListTimeout);
      }
      if (recent.isNotEmpty) {
        var lists = const <SmartListNewCount>[];
        final remaining = smartListTimeout - clock.elapsed;
        if (smartListCounts != null && remaining > Duration.zero) {
          try {
            lists = await smartListCounts(recent).timeout(remaining);
          } catch (e) {
            debugPrint('Smart list counts failed (${e.runtimeType}).');
          }
        }
        await notifier.show(
          newEpisodeNotification(recent, locale(), lists: lists),
        );
      }
    }
    return !summary.allFailed;
  } catch (e) {
    debugPrint('Background refresh failed (${e.runtimeType}).');
    return false;
  }
}

/// Leaves out the episodes archived (here or on another device, as stored
/// now) before anything is counted. When the archive cannot be read in time
/// the episodes are kept: a notification that is too big beats a missing one.
Future<List<NewEpisode>> _withoutArchived(
  List<NewEpisode> episodes,
  Future<Set<EpisodeRef>> Function(List<NewEpisode> recent) archivedRefs,
  Duration timeout,
) async {
  final Set<EpisodeRef> archived;
  try {
    archived = {
      for (final r in await archivedRefs(episodes).timeout(timeout))
        EpisodeRef(normalizeFeedUrl(r.feedUrl), r.guid),
    };
  } catch (e) {
    debugPrint('Reading the archive failed (${e.runtimeType}).');
    return episodes;
  }
  return [
    for (final item in episodes)
      if (!archived.contains(
        EpisodeRef(normalizeFeedUrl(item.feedUrl), item.episode.guid),
      ))
        item,
  ];
}

List<NewEpisode> _recent(List<NewEpisode> found, DateTime now) {
  final oldest = now.subtract(notifyWindow);
  // Dated items must fall in [now - 14 days, now]: a date in the future is a
  // feed mistake (or a scheduled item), not news.
  return [
    for (final item in found)
      if (item.episode.publishedAt == null ||
          (!item.episode.publishedAt!.isBefore(oldest) &&
              !item.episode.publishedAt!.isAfter(now)))
        item,
  ];
}

/// The localized text for [episodes] (at least one): the title counts the
/// episodes, the body names up to two podcasts and how many others follow,
/// then (after " · ") how many new episodes entered each of the [lists] that
/// notify, named the same way.
NewEpisodeNotification newEpisodeNotification(
  List<NewEpisode> episodes,
  Locale locale, {
  List<SmartListNewCount> lists = const [],
}) {
  final l10n = _localizations(locale);
  // One entry per feed, in order of first appearance; two feeds may share a
  // title, so the title is only for display.
  final titles = <Uri, String>{};
  for (final item in episodes) {
    titles.putIfAbsent(item.feedUrl, () => item.podcastTitle);
  }
  final podcasts = titles.values.toList();
  final body = switch (podcasts.length) {
    0 => '',
    1 => podcasts[0],
    2 => l10n.newEpisodesNotificationBodyTwo(podcasts[0], podcasts[1]),
    _ => l10n.newEpisodesNotificationBodyMore(
      podcasts[0],
      podcasts[1],
      podcasts.length - 2,
    ),
  };
  final parts = [
    for (final l in lists) l10n.newEpisodesNotificationInList(l.count, l.name),
  ];
  final listText = switch (parts.length) {
    0 => '',
    1 => parts[0],
    2 => l10n.newEpisodesNotificationBodyTwo(parts[0], parts[1]),
    _ => l10n.newEpisodesNotificationBodyMore(
      parts[0],
      parts[1],
      parts.length - 2,
    ),
  };
  return NewEpisodeNotification(
    title: l10n.newEpisodesNotificationTitle(episodes.length),
    body: listText.isEmpty
        ? body
        : l10n.newEpisodesNotificationBodyLists(body, listText),
    channelName: l10n.newEpisodesChannelName,
    payload: episodes.length == 1
        ? browseEpisodeId(episodes[0].feedUrl, episodes[0].episode.guid)
        : null,
  );
}

AppLocalizations _localizations(Locale locale) {
  final supported = AppLocalizations.supportedLocales.any(
    (l) => l.languageCode == locale.languageCode,
  );
  return lookupAppLocalizations(
    supported ? Locale(locale.languageCode) : const Locale('en'),
  );
}
