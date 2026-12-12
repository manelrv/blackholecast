import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../data/search/feed_choice.dart';
import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../widgets/bhc_app_bar.dart';
import '../widgets/cover_image.dart';
import '../widgets/feed_error_message.dart';
import 'podcast_screen.dart';

/// A search result that is not followed: its feed is read without
/// subscribing and shown as the podcast screen ([PodcastScreen.preview]).
/// Following it turns the screen into the followed podcast, in place.
///
/// While the feed loads (or fails to) only the result's own cover, title and
/// author show, with Follow.
class PodcastPreviewScreen extends ConsumerStatefulWidget {
  const PodcastPreviewScreen({
    super.key,
    required this.result,
    this.reportFollow = false,
  });

  final SearchResult result;

  /// Following pops the screen with the followed `Podcast`, for a caller that
  /// carries on with it (the add flow). Otherwise the screen turns into the
  /// followed podcast in place.
  final bool reportFollow;

  @override
  ConsumerState<PodcastPreviewScreen> createState() =>
      _PodcastPreviewScreenState();
}

class _PodcastPreviewScreenState extends ConsumerState<PodcastPreviewScreen> {
  Podcast? _podcast;
  FeedFetchErrorKind? _error;
  bool _subscribing = false;

  /// The feed S3 chose among the result's candidates; null until loaded.
  Uri? _feedUrl;

  /// Set when followed before the feed could be read: the screen then shows
  /// the followed podcast.
  Podcast? _followed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final chosen = await chooseFeed(
        ref.read(feedFetcherProvider),
        widget.result,
        resolve: ref.read(feedPageFinderProvider).resolveIvoox,
      );
      if (!mounted) return;
      setState(() {
        _feedUrl = chosen.feedUrl;
        _podcast = chosen.podcast;
      });
    } on FeedFetchException catch (e) {
      if (mounted) setState(() => _error = e.kind);
    }
  }

  /// Follow while the feed has not loaded.
  Future<void> _subscribe() async {
    setState(() {
      _subscribing = true;
      _error = null;
    });
    try {
      final podcast = await ref
          .read(podcastRepositoryProvider)
          .subscribe(_feedUrl ?? widget.result.feedUrl);
      if (!mounted) return;
      if (widget.reportFollow) {
        Navigator.of(context).pop(podcast);
      } else {
        setState(() => _followed = podcast);
      }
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
    final followed = _followed;
    if (followed != null) return PodcastScreen(podcast: followed);
    final podcast = _podcast;
    final feedUrl = _feedUrl;
    if (podcast != null && feedUrl != null) {
      return PodcastScreen.preview(
        podcast: podcast,
        followUrl: feedUrl,
        onFollowed: widget.reportFollow ? Navigator.of(context).pop : null,
      );
    }
    final l10n = AppLocalizations.of(context);
    final result = widget.result;
    final error = _error;
    return Scaffold(
      appBar: BhcAppBar(),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CoverImage(url: result.imageUrl, size: 96),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        result.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (result.author != null) Text(result.author!),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledButton(
              key: const ValueKey('podcast-follow'),
              onPressed: _subscribing ? null : _subscribe,
              child: _subscribing
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(l10n.searchFollow),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                feedErrorMessage(l10n, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}
