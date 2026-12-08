import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../../state/providers.dart';
import '../podcast/podcast_preview_screen.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import 'person_widgets.dart';

/// "Recommended by this podcast": the shows the creator picked
/// (`podcast:podroll`), only podcasts (a `medium` of music, video... is
/// skipped). An item with a GUID is resolved through the directory (kept on
/// the device for 7 days) and shows its title and cover; when it cannot be
/// (offline, unknown) it shows only if the feed gave a title. A followed
/// podcast says so and opens; any other opens its preview, where it can be
/// followed. An item nothing can name is hidden; nothing when none is shown.
class PodrollSection extends ConsumerWidget {
  const PodrollSection({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(podrollProvider(podcast.feedUrl)).value ?? const [];
    final shown = <(int, _Shown)>[];
    for (final (i, item) in items.indexed) {
      if (item.medium != null && item.medium!.toLowerCase() != 'podcast') {
        continue;
      }
      final guid = item.feedGuid?.trim();
      final feed = item.feedUrl;
      final feedTitle = item.title?.trim();
      final found = guid == null || guid.isEmpty
          ? null
          : ref.watch(podcastByGuidProvider(guid)).value;
      if (found != null && found.title.trim().isNotEmpty) {
        shown.add((
          i,
          _Shown(found.feedUrl, found.title, found.imageUrl, found.author),
        ));
      } else if (feed != null && feedTitle != null && feedTitle.isNotEmpty) {
        shown.add((i, _Shown(feed, feedTitle, null, null)));
      } else if (feed != null) {
        // No title from the directory or the feed: only a followed podcast
        // can name it.
        shown.add((i, _Shown(feed, null, null, null)));
      }
    }
    final followed = {
      for (final p
          in ref.watch(subscriptionsProvider).value ?? const <Podcast>[])
        normalizeFeedUrl(p.feedUrl): p,
    };
    shown.removeWhere(
      (e) =>
          e.$2.title == null &&
          followed[normalizeFeedUrl(e.$2.feedUrl)] == null,
    );
    if (shown.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('podcast-podroll'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiscoverySectionHeader(
          l10n.discoveryPodrollTitle,
          subtitle: l10n.discoveryPodrollSubtitle,
        ),
        for (final (i, item) in shown)
          _PodrollRow(
            key: ValueKey('podroll-$i'),
            item: item,
            followed: followed[normalizeFeedUrl(item.feedUrl)],
          ),
      ],
    );
  }
}

/// What a row shows: the feed, a title when the feed or the directory gave
/// one, and the directory's cover and author (when it resolved the item).
class _Shown {
  const _Shown(this.feedUrl, this.title, this.imageUrl, this.author);

  final Uri feedUrl;
  final String? title;
  final Uri? imageUrl;
  final String? author;
}

class _PodrollRow extends StatelessWidget {
  const _PodrollRow({super.key, required this.item, required this.followed});

  final _Shown item;
  final Podcast? followed;

  Future<void> _open(BuildContext context) async {
    final navigator = Navigator.of(context);
    final known = followed;
    if (known != null) {
      await navigator.push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: known)),
      );
      return;
    }
    final feedUrl = item.feedUrl;
    final subscribed = await navigator.push<Podcast>(
      MaterialPageRoute(
        builder: (_) => PodcastPreviewScreen(
          result: SearchResult(
            feedUrl: feedUrl,
            title: item.title ?? feedUrl.host,
            source: SearchSource.server,
          ),
        ),
      ),
    );
    if (subscribed != null && navigator.mounted) {
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => PodcastScreen(podcast: subscribed)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    final title = item.title ?? followed?.title ?? item.feedUrl.host;
    final author = item.author?.trim();
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      leading: CoverImage(
        url: followed?.imageUrl ?? item.imageUrl,
        size: 48,
        radius: BhcShapes.of(context).row,
      ),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: author == null || author.isEmpty ? null : Text(author),
      trailing: followed == null
          ? Icon(Icons.chevron_right, color: muted)
          : Text(
              l10n.discoveryFollowing,
              style: theme.textTheme.labelMedium?.copyWith(color: muted),
            ),
      onTap: () => unawaited(_open(context)),
    );
  }
}
