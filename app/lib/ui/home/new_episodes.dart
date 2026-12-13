import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/new_episode.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_actions_menu.dart';
import '../episode/episode_detail_screen.dart';
import '../podcast/episode_row.dart' show PlayControl;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_control.dart';
import '../widgets/download_request.dart';
import '../widgets/format_duration.dart';
import '../widgets/group_label.dart';
import '../widgets/screen_header.dart';
import '../widgets/readable_width.dart';

/// How many new episodes the Home block shows before "See all".
const homeNewEpisodesLimit = 5;

/// The new episodes of every subscription at [now], newest first; null while
/// the subscriptions or the episode states load.
List<NewEpisodeItem>? watchNewEpisodes(WidgetRef ref, DateTime now) {
  final podcasts = ref.watch(subscriptionsProvider).value;
  final states = ref.watch(newEpisodeStatesProvider);
  if (podcasts == null || states == null) return null;
  return newEpisodes(podcasts, states, now);
}

/// The "New episodes" block of Home: the newest [homeNewEpisodesLimit] new
/// episodes of every subscription, grouped Today / Yesterday / Earlier, and a
/// "See all" button when there are more. Nothing when there are none.
class NewEpisodesBlock extends ConsumerWidget {
  const NewEpisodesBlock({super.key, required this.clock});

  final DateTime Function() clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = clock();
    final items = watchNewEpisodes(ref, now);
    if (items == null || items.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('home-new-episodes'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.lg,
            BhcSpacing.edge,
            0,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  l10n.homeNewEpisodes,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const SizedBox(width: BhcSpacing.md),
              Text(
                l10n.homeNewEpisodesWindow,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: BhcColors.of(context).muted,
                ),
              ),
            ],
          ),
        ),
        ...newEpisodeGroups(
          context,
          items.take(homeNewEpisodesLimit).toList(),
          now,
        ),
        if (items.length > homeNewEpisodesLimit)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.sm),
            child: TextButton(
              key: const ValueKey('home-new-episodes-all'),
              onPressed: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => NewEpisodesScreen(clock: clock),
                  ),
                ),
              ),
              child: Text(l10n.homeSeeAll(items.length)),
            ),
          ),
      ],
    );
  }
}

/// [items] (newest first) as rows under Today / Yesterday / Earlier labels.
List<Widget> newEpisodeGroups(
  BuildContext context,
  List<NewEpisodeItem> items,
  DateTime now,
) {
  final l10n = AppLocalizations.of(context);
  final widgets = <Widget>[];
  NewEpisodeDay? current;
  for (final item in items) {
    final day = newEpisodeDay(item.episode.publishedAt!, now);
    if (day != current) {
      current = day;
      widgets.add(
        GroupLabel(switch (day) {
          NewEpisodeDay.today => l10n.historyToday,
          NewEpisodeDay.yesterday => l10n.historyYesterday,
          NewEpisodeDay.earlier => l10n.homeEarlier,
        }),
      );
    }
    widgets.add(
      NewEpisodeRow(
        key: ValueKey('${item.podcast.feedUrl}\n${item.episode.guid}'),
        item: item,
      ),
    );
  }
  return widgets;
}

/// Every new episode, grouped by day (Home's "See all").
class NewEpisodesScreen extends ConsumerWidget {
  const NewEpisodesScreen({super.key, required this.clock});

  final DateTime Function() clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = clock();
    final items = watchNewEpisodes(ref, now) ?? const <NewEpisodeItem>[];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ReadableInset(
          builder: (context, inset) => ListView(
            padding: inset.add(const EdgeInsets.only(bottom: BhcSpacing.xl)),
            children: [
              ScreenHeader(title: l10n.homeNewEpisodes),
              ...newEpisodeGroups(context, items, now),
            ],
          ),
        ),
      ),
    );
  }
}

/// A new episode: cover, title, podcast and length; tap opens its detail, the
/// trailing Play control starts it like the podcast's episode list (adding it
/// to Up Next is in the long-press menu).
class NewEpisodeRow extends ConsumerWidget {
  const NewEpisodeRow({super.key, required this.item});

  final NewEpisodeItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final playback = ref.watch(playbackStateProvider).value;
    final isCurrent =
        playback?.episode?.guid == item.episode.guid &&
        playback?.podcast != null &&
        normalizeFeedUrl(playback!.podcast!.feedUrl) ==
            normalizeFeedUrl(item.podcast.feedUrl);
    final playing = isCurrent && playback.playing;
    final manager = ref.read(downloadManagerProvider);
    final download = ref
        .watch(podcastDownloadsProvider(item.podcast.feedUrl))
        .value?[item.episode.guid];
    final network = ref.watch(networkTypeProvider).value;
    final duration = item.episode.duration;
    final meta = [
      item.podcast.title,
      if (duration != null && duration > Duration.zero)
        formatDuration(duration),
    ].join(' · ');
    return EpisodeMenuRegion(
      podcast: item.podcast,
      episode: item.episode,
      child: InkWell(
        onTap: () =>
            unawaited(openEpisodeDetail(context, item.podcast, item.episode)),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            BhcSpacing.edge,
            BhcSpacing.sm,
            BhcSpacing.sm,
            BhcSpacing.sm,
          ),
          child: Row(
            children: [
              CoverImage(
                url: item.episode.imageUrl ?? item.podcast.imageUrl,
                size: 48,
                radius: BhcShapes.of(context).tile,
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.episode.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: BhcSpacing.xs),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              // A 44 x 44 slot, like the other row controls.
              SizedBox.square(
                key: ValueKey('download-slot-${item.episode.guid}'),
                dimension: 44,
                child: Center(
                  child: DownloadControl(
                    key: ValueKey('download-${item.episode.guid}'),
                    download: download,
                    wait: downloadWait(download, network),
                    onDownload: () => unawaited(
                      downloadEpisode(context, ref, item.podcast, item.episode),
                    ),
                    onCancel: () => unawaited(
                      manager.cancel(item.podcast.feedUrl, item.episode.guid),
                    ),
                    onRetry: () => unawaited(
                      manager.retry(item.podcast.feedUrl, item.episode.guid),
                    ),
                  ),
                ),
              ),
              PlayControl(
                key: ValueKey('play-${item.episode.guid}'),
                playing: playing,
                onPressed: playing
                    ? () => unawaited(ref.read(episodePlayerProvider).pause())
                    : () => ref.read(episodeTapProvider)(
                        item.podcast,
                        item.episode,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
