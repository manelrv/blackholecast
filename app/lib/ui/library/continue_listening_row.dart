import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../widgets/cover_image.dart';

enum _CardAction { markPlayed, archive }

/// The "Continue listening" row at the top of the library (S24): started,
/// unfinished, unarchived episodes, most recently played first. Nothing when
/// there are none.
class ContinueListeningRow extends ConsumerWidget {
  const ContinueListeningRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(continueListeningProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            l10n.continueListeningTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        SizedBox(
          height: 240,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => ContinueListeningCard(
              key: ValueKey(
                '${items[i].podcast.feedUrl}\n${items[i].episode.guid}',
              ),
              podcast: items[i].podcast,
              episode: items[i].episode,
              position: items[i].position,
            ),
          ),
        ),
        const Divider(height: 24),
      ],
    );
  }
}

/// One started episode: cover, titles, progress and time left. Tap resumes
/// it; the ⋮ button and a long press offer Mark played and Archive.
class ContinueListeningCard extends ConsumerStatefulWidget {
  const ContinueListeningCard({
    super.key,
    required this.podcast,
    required this.episode,
    required this.position,
  });

  final Podcast podcast;
  final Episode episode;
  final Duration position;

  @override
  ConsumerState<ContinueListeningCard> createState() =>
      _ContinueListeningCardState();
}

class _ContinueListeningCardState extends ConsumerState<ContinueListeningCard> {
  final _menu = GlobalKey<PopupMenuButtonState<_CardAction>>();

  Future<void> _onAction(_CardAction action) {
    final states = ref.read(episodeStateRepositoryProvider);
    final feed = widget.podcast.feedUrl;
    final guid = widget.episode.guid;
    return switch (action) {
      _CardAction.markPlayed => states.markPlayed(feed, guid),
      _CardAction.archive => states.archive(feed, guid),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final duration = widget.episode.duration;
    final hasLength = duration != null && duration > Duration.zero;
    final fraction = hasLength
        ? (widget.position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : null;
    final minutes = hasLength
        ? (() {
            final left = duration - widget.position;
            return left <= Duration.zero ? 1 : (left.inSeconds / 60).ceil();
          })()
        : 0;
    return SizedBox(
      width: 148,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () =>
            ref.read(episodeTapProvider)(widget.podcast, widget.episode),
        onLongPress: () => _menu.currentState?.showButtonMenu(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CoverImage(
                  url: widget.episode.imageUrl ?? widget.podcast.imageUrl,
                  size: 148,
                ),
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  child: PopupMenuButton<_CardAction>(
                    key: _menu,
                    tooltip: l10n.continueListeningOptions,
                    iconSize: 20,
                    onSelected: (a) => unawaited(_onAction(a)),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _CardAction.markPlayed,
                        child: Text(l10n.episodeMenuMarkPlayed),
                      ),
                      PopupMenuItem(
                        value: _CardAction.archive,
                        child: Text(l10n.episodeMenuArchive),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              widget.episode.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
            Text(
              widget.podcast.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            if (fraction != null) ...[
              LinearProgressIndicator(
                value: fraction,
                semanticsLabel: l10n.episodeProgress,
              ),
              Text(
                l10n.episodeRemaining(minutes),
                style: theme.textTheme.bodySmall,
              ),
            ] else
              Text(
                l10n.episodeListened(formatDuration(widget.position)),
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}
