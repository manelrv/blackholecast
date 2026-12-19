import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../domain/discover.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../state/providers.dart';
import '../add_podcast/search_result_row.dart';
import '../search/search_opener.dart';
import '../widgets/feed_error_message.dart';
import '../../l10n/generated/app_localizations.dart';
import 'discover_labels.dart';

/// A directory podcast as a search-result row on a screen that is not Search
/// (a person page): a tap opens its preview (or the podcast, when followed)
/// and Follow subscribes in place, turning into "Following".
class FollowableDiscoverRow extends ConsumerStatefulWidget {
  const FollowableDiscoverRow({
    super.key,
    required this.podcast,
    this.onFollowStart,
    this.onFollowed,
  });

  final DiscoverPodcast podcast;

  /// Called when Follow is tapped, before subscribing (Home's start block).
  final VoidCallback? onFollowStart;

  /// Called once the subscription succeeded (Home's start block).
  final VoidCallback? onFollowed;

  @override
  ConsumerState<FollowableDiscoverRow> createState() => _State();
}

class _State extends ConsumerState<FollowableDiscoverRow> {
  bool _busy = false;

  Future<void> _follow() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    widget.onFollowStart?.call();
    setState(() => _busy = true);
    try {
      await ref
          .read(podcastRepositoryProvider)
          .subscribe(widget.podcast.feedUrl);
      widget.onFollowed?.call();
    } on FeedFetchException catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subscriptions =
        ref.watch(subscriptionsProvider).value ?? const <Podcast>[];
    final feed = normalizeFeedUrl(widget.podcast.feedUrl);
    final followed = followedPodcast(subscriptions, feed);
    final result = discoverResult(widget.podcast);
    return SearchResultRow(
      result: result,
      following: followed != null,
      busy: _busy,
      enabled: !_busy,
      onOpen: () => unawaited(
        SearchOpener(
          ref,
          () => mounted ? Navigator.of(context) : null,
        ).open(result),
      ),
      onFollow: () => unawaited(_follow()),
    );
  }
}
