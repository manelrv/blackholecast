import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_preview_screen.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import 'person_widgets.dart';

/// "Recommended by this podcast": the shows the creator picked
/// (`podcast:podroll`). Only items that name a feed URL show (an item with
/// just a GUID cannot be opened without a directory lookup) and only podcasts
/// (a `medium` of music, video... is skipped). A followed podcast says so and
/// opens; any other opens its preview, where it can be followed. Nothing when
/// no item can be shown.
class PodrollSection extends ConsumerWidget {
  const PodrollSection({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(podrollProvider(podcast.feedUrl)).value ?? const [];
    final shown = [
      for (final (i, item) in items.indexed)
        if (item.feedUrl != null &&
            (item.medium == null || item.medium!.toLowerCase() == 'podcast'))
          (i, item),
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final followed = {
      for (final p
          in ref.watch(subscriptionsProvider).value ?? const <Podcast>[])
        normalizeFeedUrl(p.feedUrl): p,
    };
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
            followed: followed[normalizeFeedUrl(item.feedUrl!)],
          ),
      ],
    );
  }
}

class _PodrollRow extends StatelessWidget {
  const _PodrollRow({super.key, required this.item, required this.followed});

  final PodrollItem item;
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
    final feedUrl = item.feedUrl!;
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
    final host = item.feedUrl!.host;
    final title = item.title ?? followed?.title ?? host;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      leading: CoverImage(
        url: followed?.imageUrl,
        size: 48,
        radius: BhcRadius.row,
      ),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: title == host ? null : Text(host),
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
