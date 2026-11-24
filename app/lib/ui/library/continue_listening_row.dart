import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/orbit_ring.dart';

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
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            14,
            BhcSpacing.edge,
            9,
          ),
          child: Text(
            l10n.continueListeningTitle,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
        ),
        // A scrolling Row, not a fixed-height ListView: the row is exactly as
        // tall as its cards at any text size (at most 10 cards, so nothing
        // needs to be built lazily).
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, item) in items.indexed) ...[
                if (i > 0) const SizedBox(width: BhcSpacing.md),
                ContinueListeningCard(
                  key: ValueKey(
                    '${item.podcast.feedUrl}\n${item.episode.guid}',
                  ),
                  podcast: item.podcast,
                  episode: item.episode,
                  position: item.position,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: BhcSpacing.lg),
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
  static const double _tile = 104;
  static const double _ringRadius = 22;
  final _menu = GlobalKey<PopupMenuButtonState<_CardAction>>();

  static TextStyle? _titleStyle(ThemeData theme) =>
      theme.textTheme.titleMedium?.copyWith(
        fontFamily: BhcType.serif,
        fontFamilyFallback: BhcType.serifFallback,
        fontSize: 14,
        height: 1.2,
        fontWeight: FontWeight.w400,
      );

  static TextStyle? _smallStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: BhcColors.of(context).muted);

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
    final serif = _titleStyle(theme);
    final small = _smallStyle(context);
    return SizedBox(
      width: _tile,
      child: InkWell(
        borderRadius: BorderRadius.circular(BhcRadius.row),
        onTap: () =>
            ref.read(episodeTapProvider)(widget.podcast, widget.episode),
        onLongPress: () => _menu.currentState?.showButtonMenu(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                Semantics(
                  label: l10n.episodeProgress,
                  value: fraction == null
                      ? null
                      : '${(fraction * 100).round()}%',
                  child: OrbitRing(
                    size: _tile,
                    value: fraction ?? 0,
                    borderRadius: _ringRadius,
                    inset: 8,
                    child: CoverImage(
                      url: widget.episode.imageUrl ?? widget.podcast.imageUrl,
                      size: _tile - 16,
                      radius: BhcRadius.tile,
                    ),
                  ),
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
            const SizedBox(height: 7),
            Text(
              widget.episode.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: serif,
            ),
            Text(
              widget.podcast.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
            const SizedBox(height: 2),
            Text(
              fraction != null
                  ? l10n.episodeRemaining(minutes)
                  : l10n.episodeListened(formatDuration(widget.position)),
              style: small,
            ),
          ],
        ),
      ),
    );
  }
}
