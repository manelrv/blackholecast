import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart' show FeedFetchException;
import '../../data/local_files/ivoox_lookup.dart';
import '../../domain/local_files.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';
import '../../state/providers.dart';
import '../widgets/feed_error_message.dart';

/// "Look up on iVoox" (S16) for [file]: asks iVoox, only now and only for the
/// id in the file name, shows progress, fills the row and offers to follow the
/// podcast. A failure says why, changes nothing and is not retried: the user
/// can tap again.
Future<void> lookUpOnIvoox(
  BuildContext context,
  WidgetRef ref,
  LocalFile file,
) async {
  final id = file.ivooxLookupId;
  if (id == null) return;
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  // showDialog uses the root navigator: pop the progress dialog from there.
  final navigator = Navigator.of(context, rootNavigator: true);
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(width: 16),
              Flexible(child: Text(l10n.myFilesLookupProgress)),
            ],
          ),
        ),
      ),
    ),
  );
  final IvooxLookupFound found;
  var offerFollow = false;
  try {
    found = await ref.read(ivooxLookupProvider).lookup(id);
    // Before anything is written: what is read here can fail, and a failure
    // after the write would report an error for a file that did change.
    offerFollow = await _canOfferFollow(ref, found);
    await ref
        .read(localFileLibraryProvider)
        .completeFromLookup(file.id, found.match);
  } on IvooxLookupException catch (e) {
    navigator.pop();
    say(switch (e.failure) {
      IvooxLookupFailure.notFound => l10n.myFilesLookupNotFound,
      IvooxLookupFailure.network => l10n.myFilesLookupNetworkError,
      IvooxLookupFailure.parse => l10n.myFilesLookupParseError,
    });
    return;
  } on Object {
    navigator.pop();
    say(l10n.myFilesActionFailed);
    return;
  }
  navigator.pop();
  if (!context.mounted) return;
  final follow = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.myFilesLookupFoundTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            found.match.title,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(found.match.podcast),
          const SizedBox(height: 12),
          Text(l10n.myFilesLookupFoundBody),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.myFilesLookupClose),
        ),
        if (offerFollow)
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.myFilesLookupFollow(found.match.podcast)),
          ),
      ],
    ),
  );
  if (follow != true) return;
  try {
    await ref.read(podcastRepositoryProvider).subscribe(found.followFeed);
    say(l10n.myFilesLookupFollowing(found.match.podcast));
  } on FeedFetchException catch (e) {
    say(feedErrorMessage(l10n, e.kind));
  } on Object {
    say(l10n.myFilesActionFailed);
  }
}

/// Whether to offer Follow for the podcast of [found]: only when its identity
/// is confirmed (its iVoox page was read and named its feed, see
/// [IvooxLookupFound.followFeedConfirmed]) and neither that feed nor the mirror
/// is followed. When that cannot be told (page unread, no feed named,
/// subscriptions unreadable) there is no offer rather than a possible
/// duplicate; the found data is still shown and the podcast can be followed
/// from Search.
Future<bool> _canOfferFollow(WidgetRef ref, IvooxLookupFound found) async {
  if (!found.followFeedConfirmed) return false;
  try {
    final subscriptions = await ref.read(subscriptionsProvider.future);
    final feeds = {
      normalizeFeedUrl(found.feed),
      normalizeFeedUrl(found.followFeed),
    };
    return !subscriptions.any(
      (p) => feeds.contains(normalizeFeedUrl(p.feedUrl)),
    );
  } on Object {
    return false;
  }
}
