import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../widgets/download_request.dart';
import 'episode_detail_screen.dart';
import 'transcribe_episode.dart';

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

/// An item a surface puts at the top of the episode actions menu (its own
/// items: Remove, Move to end...), before the shared ones.
class EpisodeMenuItem {
  const EpisodeMenuItem({required this.label, required this.onSelected});

  final String label;
  final FutureOr<void> Function() onSelected;
}

/// The episode actions menu (S9), shared by every surface that shows an
/// episode: [leading] items first, then Download, Mark as played, Play next,
/// Add to end, Archive, Transcribe, Details and (with [onSelect]) Select.
///
/// [context] is the row's: a long press passes no [at] and the menu opens at
/// the row, a right-click passes the pointer position. A caller that already
/// knows the listening state and the download of the episode passes them as
/// [known]; otherwise they are read here. [inQueue] drops Add to end: the
/// queue's own Move to end does that for an episode already queued.
Future<void> showEpisodeActionsMenu(
  BuildContext context,
  WidgetRef ref, {
  required Podcast podcast,
  required Episode episode,
  Offset? at,
  List<EpisodeMenuItem> leading = const [],
  ({EpisodeState state, EpisodeDownload? download})? known,
  VoidCallback? onSelect,
  bool inQueue = false,
}) async {
  final l10n = AppLocalizations.of(context);
  final box = context.findRenderObject()! as RenderBox;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
  final feed = podcast.feedUrl;
  // A file of My files: no download, archive or detail screen.
  final isLocal = isLocalFeedUrl(feed);
  final EpisodeState state;
  final EpisodeDownload? download;
  if (known != null) {
    state = known.state;
    download = known.download;
  } else {
    state = await ref
        .read(episodeStateRepositoryProvider)
        .get(feed, episode.guid);
    download = isLocal
        ? null
        : await ref.read(downloadManagerProvider).get(feed, episode.guid);
  }
  final canTranscribe = await canTranscribeEpisode(ref, podcast, episode);
  if (!context.mounted) return;
  final playback = ref.read(playbackStateProvider).value;
  final isCurrent =
      playback?.episode?.guid == episode.guid &&
      playback?.podcast != null &&
      normalizeFeedUrl(playback!.podcast!.feedUrl) == normalizeFeedUrl(feed);
  final picked = await showMenu<Object>(
    context: context,
    position: RelativeRect.fromRect(
      // A right-click opens at the pointer, a long press at the row.
      at == null ? origin & box.size : overlay.globalToLocal(at) & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      for (final item in leading)
        PopupMenuItem<Object>(value: item, child: Text(item.label)),
      if (download == null && !isLocal)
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
        if (!inQueue)
          PopupMenuItem(
            value: _EpisodeAction.addLast,
            child: Text(l10n.episodeMenuAddLast),
          ),
      ],
      if (!isLocal)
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
      if (!isLocal)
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
  if (picked == null || !context.mounted) return;
  if (picked is EpisodeMenuItem) {
    await picked.onSelected();
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final states = ref.read(episodeStateRepositoryProvider);
  switch (picked as _EpisodeAction) {
    case _EpisodeAction.download:
      await downloadEpisode(context, ref, podcast, episode);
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
      final next = picked == _EpisodeAction.playNext;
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

/// Wraps an episode surface (card, tile, row) so a long press opens the
/// episode actions menu at the row and a right-click at the pointer (S7, S9).
/// The wrapped widget keeps its own tap.
class EpisodeMenuRegion extends ConsumerWidget {
  const EpisodeMenuRegion({
    super.key,
    required this.podcast,
    required this.episode,
    this.leading = const [],
    required this.child,
  });

  final Podcast podcast;
  final Episode episode;
  final List<EpisodeMenuItem> leading;
  final Widget child;

  Future<void> _show(BuildContext context, WidgetRef ref, {Offset? at}) =>
      showEpisodeActionsMenu(
        context,
        ref,
        podcast: podcast,
        episode: episode,
        at: at,
        leading: leading,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    onLongPress: () => unawaited(_show(context, ref)),
    onSecondaryTapUp: (details) =>
        unawaited(_show(context, ref, at: details.globalPosition)),
    child: child,
  );
}
