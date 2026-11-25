import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

import '../domain/background_refresh.dart';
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
Future<bool> runBackgroundRefresh({
  required PodcastRepository repository,
  required PlaybackSettingsRepository settings,
  required NewEpisodeNotifier notifier,
  required DateTime Function() now,
  required Locale Function() locale,
  Future<List<SmartListNewCount>> Function(List<NewEpisode> recent)?
  smartListCounts,
  Duration smartListTimeout = const Duration(seconds: 5),
}) async {
  try {
    final summary = await repository.refreshAll();
    final notify = (await settings.watch().first).notifyNewEpisodes;
    if (notify) {
      final recent = _recent(summary.newEpisodes, now());
      if (recent.isNotEmpty) {
        var lists = const <SmartListNewCount>[];
        if (smartListCounts != null) {
          try {
            lists = await smartListCounts(recent).timeout(smartListTimeout);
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
