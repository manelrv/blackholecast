import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_label.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_actions_menu.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/ivoox_preview_notice.dart';
import '../settings/settings_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../downloads/download_stall.dart';
import '../widgets/download_control.dart';
import '../widgets/download_request.dart';
import '../widgets/episode_parts.dart';
import '../widgets/episode_selection.dart' show SelectionCheck;
import '../widgets/transcript_mark.dart';

/// The meta line of a row: "22 Nov 2026 · 1 h 11 min"; once started,
/// "… · 1 h 8 min left" (or what was listened when the length is unknown).
String episodeMetaLine(
  AppLocalizations l10n,
  Episode episode,
  EpisodeState state,
) {
  final date = episode.publishedAt;
  final length = episodeLengthText(l10n, episode, state);
  return [if (date != null) l10n.episodeDate(date), ?length].join(' · ');
}

/// Width of the Date column of the table layout.
const double kEpisodeDateColumn = 112;

/// Width of the Duration column of the table layout.
const double kEpisodeDurationColumn = 104;

/// The header row of the table layout (large windows): Episode, Date and
/// Duration over the columns of [EpisodeRow.table]. Decorative for screen
/// readers (the cells carry their own text).
class EpisodeTableHeader extends StatelessWidget {
  const EpisodeTableHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: BhcColors.of(context).muted,
      letterSpacing: 1.4,
      fontWeight: BhcType.label,
    );
    Widget cell(String text, {double? width}) {
      final label = Text(text.toUpperCase(), style: style);
      return width == null
          ? Expanded(child: label)
          : SizedBox(width: width, child: label);
    }

    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsetsDirectional.only(
          start: BhcSpacing.edge,
          end: BhcSpacing.sm,
          top: BhcSpacing.sm,
          bottom: BhcSpacing.xs,
        ),
        child: Row(
          key: const ValueKey('episode-table-header'),
          children: [
            // The thumbnail (56) and the gap ListTile leaves after it (16).
            const SizedBox(width: 56 + 16),
            cell(l10n.podcastColumnEpisode),
            cell(l10n.podcastColumnDate, width: kEpisodeDateColumn),
            cell(l10n.podcastColumnDuration, width: kEpisodeDurationColumn),
            // The download control and the play control.
            const SizedBox(width: 44),
            const SizedBox(width: 44),
          ],
        ),
      ),
    );
  }
}

/// One episode of the podcast screen: thumbnail, stripped title, meta line,
/// progress when started, one play control. A tap opens the episode detail;
/// the long-press menu holds
/// download, mark played, queue and archive.
class EpisodeRow extends ConsumerWidget {
  const EpisodeRow({
    super.key,
    required this.podcast,
    required this.episode,
    required this.state,
    required this.queued,
    required this.download,
    required this.onPlay,
    this.showPodcast = false,
    this.followed = true,
    this.followForDownload,
    this.onOpen,
    this.expanded = false,
    this.table = false,
    this.selected,
    this.onSelect,
    this.onToggle,
  });

  /// Whether the row is picked in selection mode; null when the screen is not
  /// in selection mode. In selection mode a tap or long press calls
  /// [onToggle], and the row has no play control.
  final bool? selected;

  /// Starts selection mode with this row picked ("Select" in the menu); null
  /// leaves the entry out.
  final VoidCallback? onSelect;

  /// Toggles this row in selection mode.
  final VoidCallback? onToggle;

  /// What a tap does instead of opening the episode detail (the podcast
  /// screen unfolds the row inline on wide windows); null keeps the detail.
  final VoidCallback? onOpen;

  /// Whether the row is unfolded (only the semantics and the chevron differ;
  /// the unfolded part is drawn by the caller under the row).
  final bool expanded;

  /// Table layout (large windows): date and duration move out of the meta
  /// line into aligned columns, under the header of [EpisodeTableHeader].
  final bool table;

  /// False in the preview of a podcast that is not followed: no actions menu,
  /// whose entries all write for a followed podcast. Play and the detail
  /// stay; the download button asks to follow first (see [downloadEpisode]).
  final bool followed;

  /// How the download button follows a podcast that is not [followed]; null
  /// subscribes plainly.
  final FollowPodcast? followForDownload;

  /// Shows the podcast name above the meta line: for lists that mix podcasts.
  final bool showPodcast;

  final Podcast podcast;
  final Episode episode;
  final EpisodeState state;
  final bool queued;

  /// Null when the episode is not downloaded.
  final EpisodeDownload? download;

  /// The round play button: plays the episode, no navigation. A tap on the
  /// row opens the episode detail screen instead.
  final VoidCallback onPlay;

  Future<void> _showMenu(BuildContext context, WidgetRef ref, {Offset? at}) =>
      showEpisodeActionsMenu(
        context,
        ref,
        podcast: podcast,
        episode: episode,
        at: at,
        known: (state: state, download: download),
        onSelect: onSelect,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final playback = ref.watch(playbackStateProvider).value;
    final network = ref.watch(networkTypeProvider).value;
    final wait = downloadWait(download, network);
    final isCurrent =
        playback?.episode?.guid == episode.guid &&
        playback?.podcast != null &&
        normalizeFeedUrl(playback!.podcast!.feedUrl) ==
            normalizeFeedUrl(podcast.feedUrl);
    final playing = isCurrent && playback.playing;
    final played = state.played;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final stalled = watchDownloadStalled(ref, download);
    final status = downloadsOverMobile(download, network) && !stalled
        ? l10n.episodeDownloadUsingMobileData
        : downloadStatusText(l10n, download, wait: wait, stalled: stalled);
    final title = displayEpisodeTitle(podcast.title, episode.title);
    final label = _label(l10n, episode, title);
    final preview = watchIvooxPreview(ref, episode) != null;
    final meta = episodeMetaLine(l10n, episode, state);
    final fraction = episodeProgressFraction(episode, state);
    final manager = ref.read(downloadManagerProvider);
    // Always before Play: starts a download, shows its progress, cancels or
    // retries it, and marks a downloaded episode.
    // It has a 44 x 44 slot in every state, like Play, so rows line up.
    final downloadControl = SizedBox.square(
      key: ValueKey('download-slot-${episode.guid}'),
      dimension: 44,
      child: Center(
        child: DownloadControl(
          key: ValueKey('download-${episode.guid}'),
          download: download,
          wait: wait,
          onDownload: () => unawaited(
            downloadEpisode(
              context,
              ref,
              podcast,
              episode,
              follow: followForDownload,
            ),
          ),
          onCancel: () =>
              unawaited(manager.cancel(podcast.feedUrl, episode.guid)),
          onRetry: () =>
              unawaited(manager.retry(podcast.feedUrl, episode.guid)),
        ),
      ),
    );
    final dateText = episode.publishedAt == null
        ? null
        : l10n.episodeDate(episode.publishedAt!);
    final lengthText = episodeLengthText(l10n, episode, state);
    final tile = ListTile(
      contentPadding: const EdgeInsetsDirectional.only(
        start: BhcSpacing.edge,
        end: BhcSpacing.sm,
        top: BhcSpacing.xs,
        bottom: BhcSpacing.xs,
      ),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: BhcSpacing.md),
              child: Semantics(
                selected: selected,
                child: SelectionCheck(
                  key: ValueKey('select-${episode.guid}'),
                  selected: selected!,
                ),
              ),
            ),
          CoverImage(
            url: episode.imageUrl ?? podcast.imageUrl,
            size: 56,
            radius: BhcShapes.of(context).row,
          ),
        ],
      ),
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium?.copyWith(
          fontFamily: BhcTypography.of(context).display,
          fontWeight: BhcType.medium,
          fontSize: 15,
          height: 1.25,
          color: played ? colors.muted : colors.text,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showPodcast)
            Text(
              podcast.title,
              key: ValueKey('episode-podcast-${episode.guid}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          if (label != null) Text(label, style: muted),
          Wrap(
            spacing: BhcSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!table && meta.isNotEmpty) Text(meta, style: muted),
              if (preview) Text(l10n.episodePreviewLabel, style: muted),
              if (episode.type == EpisodeType.trailer)
                Text(l10n.episodeTrailerLabel, style: muted),
              if (played)
                Icon(
                  Icons.check_circle,
                  size: 14,
                  color: colors.muted,
                  semanticLabel: l10n.episodePlayed,
                ),
              if (queued && !isCurrent)
                Icon(
                  Icons.queue_music,
                  size: 14,
                  color: colors.muted,
                  semanticLabel: l10n.episodeQueued,
                ),
            ],
          ),
          TranscriptMarkLine(podcast: podcast, episode: episode),
          if (fraction != null)
            Padding(
              padding: const EdgeInsets.only(top: BhcSpacing.xs),
              child: EpisodeProgressBar(value: fraction),
            ),
          if (status != null)
            Text(
              status,
              style: download?.status == DownloadStatus.failed
                  ? muted?.copyWith(color: theme.colorScheme.error)
                  : muted,
            ),
          // Automatic downloads are Wi-Fi only by design: the mobile data
          // switch is not what they wait for, so no warning about it.
          if (wait == DownloadWait.wifi && !(download?.auto ?? false))
            MobileDataOffNotice(
              onOpenSettings: () => openSettingsAtDownloads(context),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (table) ...[
            SizedBox(
              width: kEpisodeDateColumn,
              child: Text(dateText ?? '', style: muted),
            ),
            SizedBox(
              width: kEpisodeDurationColumn,
              child: Text(lengthText ?? '', style: muted),
            ),
          ],
          if (selected == null) ...[
            downloadControl,
            PlayControl(
              key: ValueKey('play-${episode.guid}'),
              playing: playing,
              onPressed: playing
                  ? () => unawaited(ref.read(episodePlayerProvider).pause())
                  : onPlay,
            ),
          ] else
            SizedBox(width: table ? 88 : null, height: 44),
        ],
      ),
      onTap: selected == null
          ? (onOpen ??
                () => unawaited(openEpisodeDetail(context, podcast, episode)))
          : onToggle,
      onLongPress: selected == null
          ? (followed ? () => unawaited(_showMenu(context, ref)) : null)
          : onToggle,
    );
    // A right-click does what a long press does (a ListTile has no hook for
    // it); this adds no ink and no semantics.
    final row = GestureDetector(
      onSecondaryTapUp: (details) {
        if (selected != null) return onToggle?.call();
        if (followed) {
          unawaited(_showMenu(context, ref, at: details.globalPosition));
        }
      },
      child: tile,
    );
    return onOpen == null || selected != null
        ? row
        : Semantics(expanded: expanded, child: row);
  }

  /// The season/episode line; null when there is none or the displayed
  /// [title] already states it.
  static String? _label(AppLocalizations l10n, Episode episode, String title) {
    if (titleStatesEpisodeLabel(
      title,
      numberDisplay: episode.numberDisplay,
      season: episode.season,
      number: episode.number,
    )) {
      return null;
    }
    final display = episode.numberDisplay;
    if (display != null && display.isNotEmpty) return display;
    final season = episode.season;
    final number = episode.number;
    final text = number == null ? null : _formatNumber(number);
    if (season != null && text != null) {
      return l10n.episodeSeasonNumber(season, text);
    }
    if (text != null) return l10n.episodeNumber(text);
    if (season != null) return l10n.episodeSeason(season);
    return null;
  }

  static String _formatNumber(double n) =>
      n == n.truncateToDouble() ? n.toInt().toString() : n.toString();
}

/// The one play control of a row: an outlined circle in the text colour;
/// amber fill and a pause glyph only for the episode that is playing.
class PlayControl extends StatelessWidget {
  const PlayControl({
    super.key,
    required this.playing,
    required this.onPressed,
  });

  final bool playing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    return Semantics(
      button: true,
      label: playing ? l10n.playerPause : l10n.playerPlay,
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: playing ? colors.ring : null,
                border: playing
                    ? null
                    : Border.all(color: colors.text, width: 1.5),
              ),
              child: Icon(
                playing ? Icons.pause : Icons.play_arrow,
                size: 20,
                color: playing ? colors.onRing : colors.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
