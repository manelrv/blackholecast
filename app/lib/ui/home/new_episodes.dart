import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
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

/// How many podcasts (a block or a single row each) the Home block shows
/// before "See all".
const homeNewEpisodesLimit = 5;

/// When [publishedAt] was, for a row or a block header: "Today 9:05 AM",
/// "Yesterday 6:00 PM", else the short date with the weekday.
String newEpisodeWhen(
  BuildContext context,
  DateTime publishedAt,
  DateTime now,
) {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final local = publishedAt.toLocal();
  return switch (newEpisodeDay(publishedAt, now)) {
    NewEpisodeDay.today =>
      '${l10n.historyToday} ${DateFormat.jm(locale).format(local)}',
    NewEpisodeDay.yesterday =>
      '${l10n.historyYesterday} ${DateFormat.jm(locale).format(local)}',
    NewEpisodeDay.earlier => DateFormat.MMMEd(locale).format(local),
  };
}

/// The new episodes of every subscription at [now], newest first; null while
/// the subscriptions or the episode states load.
List<NewEpisodeItem>? watchNewEpisodes(WidgetRef ref, DateTime now) {
  final podcasts = ref.watch(subscriptionsProvider).value;
  final states = ref.watch(newEpisodeStatesProvider);
  if (podcasts == null || states == null) return null;
  return newEpisodes(podcasts, states, now);
}

/// The "New episodes" block of Home: the new episodes of every subscription
/// grouped by podcast, newest podcast first, at most [homeNewEpisodesLimit]
/// podcasts and a "See all" button when there are more. A podcast with several
/// new episodes is a block (a header button and its newest episode; a tap on
/// the header opens the rest in place), one with a single new episode is a
/// plain row. Nothing when there are none.
///
/// Which blocks are open lives in this widget's state: kept while Home lives
/// (coming back from an episode), gone with a new visit.
class NewEpisodesBlock extends ConsumerStatefulWidget {
  const NewEpisodesBlock({super.key, required this.clock});

  final DateTime Function() clock;

  @override
  ConsumerState<NewEpisodesBlock> createState() => _NewEpisodesBlockState();
}

class _NewEpisodesBlockState extends ConsumerState<NewEpisodesBlock> {
  /// Feed URLs of the open blocks.
  final _open = <String>{};

  void _toggle(String feed) => setState(() {
    if (!_open.remove(feed)) _open.add(feed);
  });

  @override
  Widget build(BuildContext context) {
    final now = widget.clock();
    final items = watchNewEpisodes(ref, now);
    if (items == null || items.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final groups = groupNewEpisodes(items);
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
        for (final group in groups.take(homeNewEpisodesLimit))
          if (group.episodes.length == 1)
            NewEpisodeRow(
              key: _rowKey(group.podcast, group.episodes.single),
              item: NewEpisodeItem(group.podcast, group.episodes.single),
              when: newEpisodeWhen(
                context,
                group.episodes.single.publishedAt!,
                now,
              ),
            )
          else
            _PodcastBlock(
              group: group,
              now: now,
              open: _open.contains(group.podcast.feedUrl.toString()),
              onToggle: () => _toggle(group.podcast.feedUrl.toString()),
            ),
        // Whenever Home does not show every new episode, judged on the
        // collapsed layout so opening a block never removes the button: a
        // block hides its older episodes, and podcasts past the limit hide.
        if (groups.length > homeNewEpisodesLimit ||
            groups.any((g) => g.episodes.length > 1))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.sm),
            child: TextButton(
              key: const ValueKey('home-new-episodes-all'),
              onPressed: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => NewEpisodesScreen(clock: widget.clock),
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

Key _rowKey(Podcast podcast, Episode episode) =>
    ValueKey('${podcast.feedUrl}\n${episode.guid}');

/// A podcast with several new episodes: the header button, its newest
/// episode, and the rest in an [AnimatedSize] that is instant when the
/// platform asks to reduce motion.
class _PodcastBlock extends StatelessWidget {
  const _PodcastBlock({
    required this.group,
    required this.now,
    required this.open,
    required this.onToggle,
  });

  final NewEpisodeGroup group;
  final DateTime now;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final podcast = group.podcast;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : BhcMotion.of(context).scroll;
    NewEpisodeRow row(Episode e) => NewEpisodeRow(
      key: _rowKey(podcast, e),
      item: NewEpisodeItem(podcast, e),
      when: newEpisodeWhen(context, e.publishedAt!, now),
      inBlock: true,
    );
    final rest = open
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final e in group.episodes.skip(1)) row(e)],
          )
        : const SizedBox(width: double.infinity);
    return Padding(
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BlockHeader(
            group: group,
            now: now,
            open: open,
            duration: duration,
            onTap: onToggle,
          ),
          row(group.episodes.first),
          if (reduce)
            rest
          else
            AnimatedSize(
              duration: duration,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: rest,
            ),
        ],
      ),
    );
  }
}

/// The header button of a block: cover, name, "{n} new · latest time" and a
/// chevron in a 44 dp slot.
class _BlockHeader extends StatelessWidget {
  const _BlockHeader({
    required this.group,
    required this.now,
    required this.open,
    required this.duration,
    required this.onTap,
  });

  final NewEpisodeGroup group;
  final DateTime now;
  final bool open;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final shapes = BhcShapes.of(context);
    final podcast = group.podcast;
    final count = l10n.homeNewCount(group.episodes.length);
    final when = newEpisodeWhen(
      context,
      group.episodes.first.publishedAt!,
      now,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.lg),
      child: Semantics(
        key: ValueKey('new-block-${podcast.feedUrl}'),
        button: true,
        expanded: open,
        label: l10n.homeNewBlockLabel(
          podcast.title,
          group.episodes.length,
          when,
        ),
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: theme.colorScheme.surfaceContainerLow,
          shape: shapes.border(
            shapes.card,
            side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
          ),
          child: InkWell(
            onTap: onTap,
            customBorder: shapes.border(shapes.card),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  BhcSpacing.md,
                  BhcSpacing.sm,
                  BhcSpacing.xs,
                  BhcSpacing.sm,
                ),
                child: Row(
                  children: [
                    CoverImage(
                      url: podcast.imageUrl,
                      size: 40,
                      radius: shapes.tile,
                    ),
                    const SizedBox(width: BhcSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            podcast.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: colors.text,
                            ),
                          ),
                          Text(
                            '$count · $when',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox.square(
                      dimension: BhcSpacing.touch,
                      child: Center(
                        child: AnimatedRotation(
                          turns: open ? 0.5 : 0,
                          duration: duration,
                          child: Icon(Icons.expand_more, color: colors.text),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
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
///
/// On Home, [when] (see [newEpisodeWhen]) says when it came out, since the
/// day labels are gone; [inBlock] is a row under a podcast's header, which
/// already names the podcast and shows its cover, so the row drops both.
class NewEpisodeRow extends ConsumerWidget {
  const NewEpisodeRow({
    super.key,
    required this.item,
    this.when,
    this.inBlock = false,
  });

  final NewEpisodeItem item;
  final String? when;
  final bool inBlock;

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
    final length = duration != null && duration > Duration.zero
        ? formatDuration(duration)
        : null;
    // Lines under the title: podcast and length (the full list), or, on
    // Home, the podcast (not in a block) and when · length.
    final metaLines = [
      if (when == null) [item.podcast.title, ?length].join(' · '),
      if (when != null && !inBlock) item.podcast.title,
      if (when != null) [when!, ?length].join(' · '),
    ];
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
              if (!inBlock) ...[
                CoverImage(
                  url: item.episode.imageUrl ?? item.podcast.imageUrl,
                  size: 48,
                  radius: BhcShapes.of(context).tile,
                ),
                const SizedBox(width: BhcSpacing.md),
              ],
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
                    for (final line in metaLines)
                      Text(
                        line,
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
