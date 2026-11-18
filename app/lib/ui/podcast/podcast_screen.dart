import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_order.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/mini_player.dart';
import '../widgets/cover_image.dart';

enum _MenuAction { unsubscribe }

enum _EpisodeAction { playNext, addLast }

/// A subscribed podcast and its episodes, in listening order.
class PodcastScreen extends ConsumerWidget {
  const PodcastScreen({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final episodes = sortEpisodes(podcast.episodes, podcast.type);
    final onEpisodeTap = ref.watch(episodeTapProvider);
    final states =
        ref.watch(episodeStatesProvider(podcast.feedUrl)).value ?? const {};
    final feed = normalizeFeedUrl(podcast.feedUrl);
    final queued = {
      for (final entry in ref.watch(queueProvider).value ?? const [])
        if (normalizeFeedUrl(entry.podcast.feedUrl) == feed) entry.episode.guid,
    };
    return Scaffold(
      bottomNavigationBar: const MiniPlayer(),
      appBar: AppBar(
        actions: [
          PopupMenuButton<_MenuAction>(
            tooltip: l10n.moreOptions,
            onSelected: (_) async {
              final navigator = Navigator.of(context);
              await ref
                  .read(podcastRepositoryProvider)
                  .unsubscribe(podcast.feedUrl);
              navigator.pop();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _MenuAction.unsubscribe,
                child: Text(l10n.unsubscribe),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CoverImage(url: podcast.imageUrl, size: 96),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        podcast.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (podcast.author != null) Text(podcast.author!),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final episode in episodes)
            _EpisodeTile(
              key: ValueKey(episode.guid),
              podcast: podcast,
              episode: episode,
              state: states[episode.guid] ?? const EpisodeState(),
              queued: queued.contains(episode.guid),
              onTap: () => onEpisodeTap(podcast, episode),
            ),
        ],
      ),
    );
  }
}

/// One episode row: tap plays it; the ⋮ button and a long press open the
/// menu that queues it (S4); a marker shows that it is queued.
class _EpisodeTile extends ConsumerStatefulWidget {
  const _EpisodeTile({
    super.key,
    required this.podcast,
    required this.episode,
    required this.state,
    required this.queued,
    required this.onTap,
  });

  final Podcast podcast;
  final Episode episode;
  final EpisodeState state;
  final bool queued;
  final VoidCallback onTap;

  @override
  ConsumerState<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends ConsumerState<_EpisodeTile> {
  final _menu = GlobalKey<PopupMenuButtonState<_EpisodeAction>>();

  Future<void> _onAction(_EpisodeAction action) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final queue = ref.read(queueRepositoryProvider);
    final message = switch (action) {
      _EpisodeAction.playNext => l10n.queueAddedNext,
      _EpisodeAction.addLast => l10n.queueAddedLast,
    };
    await switch (action) {
      _EpisodeAction.playNext => queue.playNext(widget.podcast, widget.episode),
      _EpisodeAction.addLast => queue.addLast(widget.podcast, widget.episode),
    };
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final playing = ref.watch(playbackStateProvider).value;
    // S3: the episode that plays is not in the queue, and cannot be queued.
    final isCurrent =
        playing?.episode?.guid == widget.episode.guid &&
        playing?.podcast != null &&
        normalizeFeedUrl(playing!.podcast!.feedUrl) ==
            normalizeFeedUrl(widget.podcast.feedUrl);
    return ListTile(
      title: Text(widget.episode.title),
      subtitle: _EpisodeDetails(episode: widget.episode, state: widget.state),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.queued && !isCurrent)
            Icon(
              Icons.queue_music,
              size: 20,
              semanticLabel: l10n.episodeQueued,
            ),
          if (!isCurrent)
            PopupMenuButton<_EpisodeAction>(
              key: _menu,
              tooltip: l10n.episodeOptions,
              onSelected: _onAction,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _EpisodeAction.playNext,
                  child: Text(l10n.episodeMenuPlayNext),
                ),
                PopupMenuItem(
                  value: _EpisodeAction.addLast,
                  child: Text(l10n.episodeMenuAddLast),
                ),
              ],
            ),
        ],
      ),
      onTap: widget.onTap,
      onLongPress: () => _menu.currentState?.showButtonMenu(),
    );
  }
}

class _EpisodeDetails extends StatelessWidget {
  const _EpisodeDetails({required this.episode, required this.state});

  final Episode episode;
  final EpisodeState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = _label(l10n, episode);
    final date = episode.publishedAt;
    final duration = episode.duration;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) Text(label),
        Wrap(
          spacing: 12,
          children: [
            if (date != null) Text(l10n.episodeDate(date)),
            if (duration != null) Text(formatDuration(duration)),
          ],
        ),
        ..._progress(context, l10n),
      ],
    );
  }

  /// The played marker, or the progress of an episode that was started.
  List<Widget> _progress(BuildContext context, AppLocalizations l10n) {
    if (state.played) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Icon(
            Icons.check_circle,
            size: 18,
            semanticLabel: l10n.episodePlayed,
          ),
        ),
      ];
    }
    final position = state.position;
    if (position <= Duration.zero) return const [];
    final duration = episode.duration;
    if (duration == null || duration <= Duration.zero) {
      return [Text(l10n.episodeListened(formatDuration(position)))];
    }
    final fraction = (position.inMilliseconds / duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    final left = duration - position;
    final minutes = left <= Duration.zero ? 1 : (left.inSeconds / 60).ceil();
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: LinearProgressIndicator(
          value: fraction,
          semanticsLabel: l10n.episodeProgress,
        ),
      ),
      Text(l10n.episodeRemaining(minutes)),
    ];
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

/// `1:02:03` for an hour or more, `5:09` below.
String formatDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${d.inMinutes}:${two(s)}';
}
