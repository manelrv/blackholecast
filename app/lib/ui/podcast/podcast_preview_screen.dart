import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../domain/episode_order.dart';
import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../widgets/cover_image.dart';
import '../widgets/feed_error_message.dart';
import 'podcast_screen.dart' show formatDuration;
import '../widgets/bhc_app_bar.dart';

/// The episodes of a search result, read from its feed without subscribing.
/// Pops with the subscribed `Podcast` when the user taps Subscribe.
class PodcastPreviewScreen extends ConsumerStatefulWidget {
  const PodcastPreviewScreen({super.key, required this.result});

  final SearchResult result;

  @override
  ConsumerState<PodcastPreviewScreen> createState() =>
      _PodcastPreviewScreenState();
}

class _PodcastPreviewScreenState extends ConsumerState<PodcastPreviewScreen> {
  Podcast? _podcast;
  FeedFetchErrorKind? _error;
  bool _subscribing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final fetched = await ref
          .read(feedFetcherProvider)
          .fetch(widget.result.feedUrl);
      if (!mounted) return;
      if (fetched is FeedUpdated) {
        setState(() => _podcast = fetched.podcast);
      } else {
        setState(() => _error = FeedFetchErrorKind.network);
      }
    } on FeedFetchException catch (e) {
      if (mounted) setState(() => _error = e.kind);
    }
  }

  Future<void> _subscribe() async {
    setState(() {
      _subscribing = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      final podcast = await ref
          .read(podcastRepositoryProvider)
          .subscribe(widget.result.feedUrl);
      if (mounted) navigator.pop(podcast);
    } on FeedFetchException catch (e) {
      if (mounted) {
        setState(() {
          _subscribing = false;
          _error = e.kind;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final result = widget.result;
    final podcast = _podcast;
    final error = _error;
    final episodes = podcast == null
        ? const <Episode>[]
        : sortEpisodes(podcast.episodes, podcast.type);
    return Scaffold(
      appBar: BhcAppBar(),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CoverImage(url: podcast?.imageUrl ?? result.imageUrl, size: 96),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        podcast?.title ?? result.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if ((podcast?.author ?? result.author) != null)
                        Text((podcast?.author ?? result.author)!),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledButton(
              onPressed: _subscribing ? null : _subscribe,
              child: _subscribing
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(l10n.subscribeButton),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                feedErrorMessage(l10n, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (podcast == null && error == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          for (final episode in episodes)
            ListTile(
              key: ValueKey(episode.guid),
              title: Text(episode.title),
              subtitle: Wrap(
                spacing: 12,
                children: [
                  if (episode.publishedAt != null)
                    Text(l10n.episodeDate(episode.publishedAt!)),
                  if (episode.duration != null)
                    Text(formatDuration(episode.duration!)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
