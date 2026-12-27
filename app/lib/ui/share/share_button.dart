import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/guid_credentials.dart';
import '../../domain/opml_files.dart' show ShareOrigin;
import '../../domain/podcast.dart';
import '../../domain/radio_station.dart';
import '../../domain/share_link.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/share.dart';
import 'share_text.dart';

/// Creates the link for [request] (progress meanwhile), then opens the share
/// sheet with [text]. On failure a message shows and nothing is shared.
/// [at]: the episode link starts at this position.
Future<void> runShare(
  BuildContext context,
  WidgetRef ref, {
  required ShareRequest request,
  required String Function(AppLocalizations l10n, Uri link) text,
  Duration? at,
}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null || !box.hasSize
      ? null
      : () {
          final r = box.localToGlobal(Offset.zero) & box.size;
          return ShareOrigin(r.left, r.top, r.width, r.height);
        }();
  final api = ref.read(shareApiProvider);
  final sharer = ref.read(fileSharerProvider);
  unawaited(
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 20),
              Flexible(child: Text(l10n.shareCreating)),
            ],
          ),
        ),
      ),
    ),
  );
  Uri link;
  try {
    link = await api.create(request);
  } on Object {
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text(l10n.shareFailed)));
    return;
  }
  navigator.pop();
  if (at != null) link = shareLinkAt(link, at);
  try {
    await sharer.shareText(text(l10n, link), origin: origin);
  } on Object {
    messenger.showSnackBar(SnackBar(content: Text(l10n.shareFailed)));
  }
}

Future<void> _shareEpisode(
  BuildContext context,
  WidgetRef ref,
  Podcast podcast,
  Episode episode, {
  Duration? at,
}) => runShare(
  context,
  ref,
  request: ShareRequest.episode(podcast, episode),
  at: at,
  text: (l10n, link) => shareEpisodeText(
    l10n,
    episode: episode.title,
    podcast: podcast.title,
    link: link,
    at: at,
  ),
);

Future<void> _shareStation(
  BuildContext context,
  WidgetRef ref,
  RadioStation station,
) => runShare(
  context,
  ref,
  request: ShareRequest.radio(station),
  text: (l10n, link) => shareRadioText(l10n, station: station.name, link: link),
);

/// Share of an episode (episode detail). Hidden for My files, private feeds
/// and episodes whose GUID carries credentials (S8 of `odd/tasks/build-22.md`).
class ShareEpisodeButton extends ConsumerWidget {
  const ShareEpisodeButton({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (guidHasUserInfo(episode.guid) ||
        !(ref.watch(feedShareableProvider(podcast.feedUrl)).value ?? false)) {
      return const SizedBox.shrink();
    }
    return IconButton(
      key: const ValueKey('share-episode'),
      tooltip: AppLocalizations.of(context).shareAction,
      icon: const Icon(Icons.ios_share),
      onPressed: () => unawaited(_shareEpisode(context, ref, podcast, episode)),
    );
  }
}

/// Share of a podcast (podcast page). Hidden for My files and private feeds.
class SharePodcastButton extends ConsumerWidget {
  const SharePodcastButton({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(feedShareableProvider(podcast.feedUrl)).value ?? false)) {
      return const SizedBox.shrink();
    }
    return IconButton(
      key: const ValueKey('share-podcast'),
      tooltip: AppLocalizations.of(context).shareAction,
      icon: const Icon(Icons.ios_share),
      onPressed: () => unawaited(
        runShare(
          context,
          ref,
          request: ShareRequest.podcast(podcast),
          text: (l10n, link) =>
              sharePodcastText(l10n, podcast: podcast.title, link: link),
        ),
      ),
    );
  }
}

/// Share in the player bar: a station is one action; an episode offers Share
/// and Share at the current minute. Nothing for My files, private feeds or
/// episodes whose GUID carries credentials.
class PlayerShareButton extends ConsumerWidget {
  const PlayerShareButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(playbackStructureProvider);
    final station = state.station;
    if (station != null) {
      return IconButton(
        key: const ValueKey('player-share'),
        tooltip: l10n.shareAction,
        icon: const Icon(Icons.ios_share),
        onPressed: () => unawaited(_shareStation(context, ref, station)),
      );
    }
    final podcast = state.podcast;
    final episode = state.episode;
    if (podcast == null || episode == null) return const SizedBox.shrink();
    if (guidHasUserInfo(episode.guid) ||
        !(ref.watch(feedShareableProvider(podcast.feedUrl)).value ?? false)) {
      return const SizedBox.shrink();
    }
    return PopupMenuButton<bool>(
      key: const ValueKey('player-share'),
      tooltip: l10n.shareAction,
      icon: const Icon(Icons.ios_share),
      onSelected: (atMinute) => unawaited(
        _shareEpisode(
          context,
          ref,
          podcast,
          episode,
          at: atMinute ? ref.read(playbackPositionProvider) : null,
        ),
      ),
      itemBuilder: (_) => [
        PopupMenuItem(value: false, child: Text(l10n.shareAction)),
        PopupMenuItem(value: true, child: Text(l10n.shareAtMinute)),
      ],
    );
  }
}
