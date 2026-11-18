import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_order.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/mini_player.dart';
import '../widgets/cover_image.dart';

enum _MenuAction { unsubscribe }

/// A subscribed podcast and its episodes, in listening order.
class PodcastScreen extends ConsumerWidget {
  const PodcastScreen({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final episodes = sortEpisodes(podcast.episodes, podcast.type);
    final onEpisodeTap = ref.watch(episodeTapProvider);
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
            ListTile(
              key: ValueKey(episode.guid),
              title: Text(episode.title),
              subtitle: _EpisodeDetails(episode: episode),
              onTap: () => onEpisodeTap(podcast, episode),
            ),
        ],
      ),
    );
  }
}

class _EpisodeDetails extends StatelessWidget {
  const _EpisodeDetails({required this.episode});

  final Episode episode;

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
      ],
    );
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
