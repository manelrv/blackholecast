import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/transcribe_episode.dart';
import '../settings/settings_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_control.dart';
import '../widgets/episode_parts.dart';
import '../widgets/episode_selection.dart' show SelectionCheck;
import '../widgets/format_bytes.dart';
import '../widgets/transcript_mark.dart';

enum _EpisodeAction {
  notes,
  transcribe,
  download,
  markPlayed,
  markUnplayed,
  select,
  playNext,
  addLast,
  deleteDownload,
  archive,
  unarchive,
}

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
            // The play control.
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

  Future<void> _onAction(
    BuildContext context,
    WidgetRef ref,
    _EpisodeAction action,
  ) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final feed = podcast.feedUrl;
    final states = ref.read(episodeStateRepositoryProvider);
    switch (action) {
      case _EpisodeAction.download:
        await ref.read(downloadManagerProvider).enqueue(podcast, episode);
      case _EpisodeAction.deleteDownload:
        await ref.read(downloadManagerProvider).delete(feed, episode.guid);
      case _EpisodeAction.markPlayed:
        await states.markPlayed(feed, episode.guid);
      case _EpisodeAction.markUnplayed:
        await states.markUnplayed(feed, episode.guid);
      case _EpisodeAction.select:
        onSelect?.call();
      case _EpisodeAction.notes:
        await openEpisodeDetail(context, podcast, episode);
      case _EpisodeAction.transcribe:
        await transcribeEpisode(context, ref, podcast, episode);
      case _EpisodeAction.archive:
        await states.archive(feed, episode.guid);
      case _EpisodeAction.unarchive:
        await states.unarchive(feed, episode.guid);
      case _EpisodeAction.playNext || _EpisodeAction.addLast:
        final queue = ref.read(queueRepositoryProvider);
        final next = action == _EpisodeAction.playNext;
        await (next
            ? queue.playNext(podcast, episode)
            : queue.addLast(podcast, episode));
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next ? l10n.queueAddedNext : l10n.queueAddedLast),
            ),
          );
    }
  }

  Future<void> _showMenu(
    BuildContext context,
    WidgetRef ref, {
    required bool isCurrent,
    Offset? at,
  }) async {
    final l10n = AppLocalizations.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final canTranscribe = await canTranscribeEpisode(ref, podcast, episode);
    if (!context.mounted) return;
    final action = await showMenu<_EpisodeAction>(
      context: context,
      position: RelativeRect.fromRect(
        // A right-click opens at the pointer, a long press at the row.
        at == null ? origin & box.size : overlay.globalToLocal(at) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        if (download == null)
          PopupMenuItem(
            value: _EpisodeAction.download,
            child: Text(l10n.episodeDownload),
          ),
        if (download?.status == DownloadStatus.downloaded)
          PopupMenuItem(
            value: _EpisodeAction.deleteDownload,
            child: Text(l10n.episodeMenuDeleteDownload),
          ),
        if (state.played)
          PopupMenuItem(
            value: _EpisodeAction.markUnplayed,
            child: Text(l10n.episodeMenuMarkUnplayed),
          )
        else
          PopupMenuItem(
            value: _EpisodeAction.markPlayed,
            child: Text(l10n.episodeMenuMarkPlayed),
          ),
        // S3: the episode that plays is not in the queue, and cannot be queued.
        if (!isCurrent) ...[
          PopupMenuItem(
            value: _EpisodeAction.playNext,
            child: Text(l10n.episodeMenuPlayNext),
          ),
          PopupMenuItem(
            value: _EpisodeAction.addLast,
            child: Text(l10n.episodeMenuAddLast),
          ),
        ],
        if (state.archived)
          PopupMenuItem(
            value: _EpisodeAction.unarchive,
            child: Text(l10n.episodeMenuUnarchive),
          )
        else
          PopupMenuItem(
            value: _EpisodeAction.archive,
            child: Text(l10n.episodeMenuArchive),
          ),
        if (canTranscribe)
          PopupMenuItem(
            value: _EpisodeAction.transcribe,
            child: Text(l10n.transcribeEpisodeAction),
          ),
        PopupMenuItem(
          value: _EpisodeAction.notes,
          child: Text(l10n.episodeMenuDetails),
        ),
        if (onSelect != null)
          PopupMenuItem(
            value: _EpisodeAction.select,
            child: Text(l10n.episodeSelect),
          ),
      ],
    );
    if (action != null && context.mounted) {
      await _onAction(context, ref, action);
    }
  }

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
    final status = downloadsOverMobile(download, network)
        ? l10n.episodeDownloadUsingMobileData
        : downloadStatusText(l10n, download, wait: wait);
    final inFlight =
        download != null && download!.status != DownloadStatus.downloaded;
    final label = _label(l10n, episode);
    final meta = episodeMetaLine(l10n, episode, state);
    final fraction = episodeProgressFraction(episode, state);
    final manager = ref.read(downloadManagerProvider);
    // Only a download that is on its way (or failed) shows a control: it is
    // the way to cancel or retry. Starting one is in the menu.
    final downloadControl = DownloadControl(
      download: download,
      wait: wait,
      onDownload: () {},
      onCancel: () => unawaited(manager.cancel(podcast.feedUrl, episode.guid)),
      onRetry: () => unawaited(manager.retry(podcast.feedUrl, episode.guid)),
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
            radius: BhcRadius.row,
          ),
        ],
      ),
      title: Text(
        displayEpisodeTitle(podcast.title, episode.title),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium?.copyWith(
          fontFamily: BhcType.display,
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
              if (played)
                Icon(
                  Icons.check_circle,
                  size: 14,
                  color: colors.muted,
                  semanticLabel: l10n.episodePlayed,
                ),
              if (download?.status == DownloadStatus.downloaded)
                Icon(
                  Icons.download_done,
                  size: 14,
                  color: colors.muted,
                  semanticLabel: l10n.episodeDownloadedSize(
                    formatBytes(
                      download!.bytes,
                      Localizations.localeOf(context).toString(),
                    ),
                  ),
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
          if (table && inFlight) downloadControl,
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
          ] else if (inFlight)
            downloadControl,
          if (selected == null)
            PlayControl(
              key: ValueKey('play-${episode.guid}'),
              playing: playing,
              onPressed: playing
                  ? () => unawaited(ref.read(episodePlayerProvider).pause())
                  : onPlay,
            )
          else
            const SizedBox(height: 44),
        ],
      ),
      onTap: selected == null
          ? (onOpen ??
                () => unawaited(openEpisodeDetail(context, podcast, episode)))
          : onToggle,
      onLongPress: selected == null
          ? () => unawaited(_showMenu(context, ref, isCurrent: isCurrent))
          : onToggle,
    );
    // A right-click does what a long press does (a ListTile has no hook for
    // it); this adds no ink and no semantics.
    final row = GestureDetector(
      onSecondaryTapUp: (details) => selected == null
          ? unawaited(
              _showMenu(
                context,
                ref,
                isCurrent: isCurrent,
                at: details.globalPosition,
              ),
            )
          : onToggle?.call(),
      child: tile,
    );
    return onOpen == null || selected != null
        ? row
        : Semantics(expanded: expanded, child: row);
  }

  static String? _label(AppLocalizations l10n, Episode episode) {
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
