import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import 'feed_error_message.dart';

/// Follows a podcast on behalf of a download; returns the stored podcast, or
/// null when it failed (the caller shows why).
typedef FollowPodcast = Future<Podcast?> Function();

/// The one way every download button, menu and bulk action starts a download.
///
/// A download needs its podcast stored (the episode row and the download row
/// would be orphans otherwise), so for a podcast that is not followed this
/// explains why and offers "Follow and download"; Cancel does nothing and no
/// subscription is made silently. Returns the stored podcast to download
/// with, or null when the user cancelled or following failed.
///
/// [follow] replaces the plain subscribe (a preview screen follows through
/// its own Follow button). Everything is read before the first await: the
/// widget may be gone by the time the user answers.
Future<Podcast?> followToDownload(
  BuildContext context,
  WidgetRef ref,
  Podcast podcast, {
  FollowPodcast? follow,
}) async {
  final repo = ref.read(podcastRepositoryProvider);
  final subscriptions = await ref.read(subscriptionsProvider.future);
  final feed = normalizeFeedUrl(podcast.feedUrl);
  for (final p in subscriptions) {
    if (normalizeFeedUrl(p.feedUrl) == feed) return p;
  }
  if (!context.mounted) return null;
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.previewDownloadTitle),
      content: Text(l10n.previewDownloadBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.dialogCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.previewDownloadConfirm),
        ),
      ],
    ),
  );
  if (confirmed != true) return null;
  if (follow != null) return follow();
  try {
    return await repo.subscribe(podcast.feedUrl);
  } on FeedFetchException catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
  } catch (_) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.feedErrorNetwork)));
  }
  return null;
}

/// Downloads [episode]: straight away for a followed podcast, after
/// [followToDownload] otherwise.
Future<void> downloadEpisode(
  BuildContext context,
  WidgetRef ref,
  Podcast podcast,
  Episode episode, {
  FollowPodcast? follow,
}) async {
  final manager = ref.read(downloadManagerProvider);
  final stored = await followToDownload(context, ref, podcast, follow: follow);
  if (stored == null) return;
  await manager.enqueue(stored, episode);
}
