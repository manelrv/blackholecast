import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../../domain/search_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../episode/episode_actions_menu.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/format_duration.dart';
import '../widgets/relative_date.dart';

/// One row of unified search results: a leading widget (cover or icon), a
/// title, one muted line and an optional trailing widget. The full form (the
/// Search screen) has 56 px covers and the screen's edge insets; the compact
/// form (the desktop panel) 40 px covers and tighter ones. [highlighted] is
/// the panel's keyboard cursor (and scrolls into view).
class SearchHitRow extends StatefulWidget {
  const SearchHitRow({
    super.key,
    required this.leading,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.snippet,
    this.highlighted = false,
    this.compact = false,
  });

  final Widget leading;
  final String title;
  final String? subtitle;

  /// A line of text under the subtitle (two lines at most): what matched.
  final String? snippet;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool highlighted;
  final bool compact;

  @override
  State<SearchHitRow> createState() => _SearchHitRowState();
}

class _SearchHitRowState extends State<SearchHitRow> {
  @override
  void didUpdateWidget(SearchHitRow old) {
    super.didUpdateWidget(old);
    if (widget.highlighted && !old.highlighted) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(
            Scrollable.ensureVisible(
              context,
              duration: Duration.zero,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            ),
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final compact = widget.compact;
    final subtitle = widget.subtitle;
    final snippet = widget.snippet;
    return Material(
      color: widget.highlighted
          ? theme.colorScheme.surfaceContainerHighest
          : Colors.transparent,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? BhcSpacing.md : BhcSpacing.edge,
            vertical: compact ? BhcSpacing.sm : BhcSpacing.md,
          ),
          child: Row(
            children: [
              widget.leading,
              SizedBox(width: compact ? BhcSpacing.md : BhcSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: BhcTypography.of(context).display,
                        fontWeight: BhcType.medium,
                        fontSize: compact ? 14 : 15,
                        height: 1.25,
                      ),
                    ),
                    if (subtitle != null && subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    if (snippet != null && snippet.isNotEmpty)
                      Text(
                        snippet,
                        key: const ValueKey('search-snippet'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              if (widget.trailing != null) widget.trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

double _cover(bool compact) => compact ? 40 : 56;

/// A podcast the listener follows: cover, title, author.
class PodcastHitRow extends StatelessWidget {
  const PodcastHitRow({
    super.key,
    required this.podcast,
    required this.onTap,
    this.highlighted = false,
    this.compact = false,
  });

  final Podcast podcast;
  final VoidCallback onTap;
  final bool highlighted;
  final bool compact;

  @override
  Widget build(BuildContext context) => SearchHitRow(
    leading: CoverImage(
      url: podcast.imageUrl,
      size: _cover(compact),
      radius: BhcShapes.of(context).row,
    ),
    title: podcast.title,
    subtitle: podcast.author?.trim(),
    onTap: onTap,
    highlighted: highlighted,
    compact: compact,
  );
}

/// An episode that matches: cover, title, "podcast · date".
class EpisodeHitRow extends StatelessWidget {
  const EpisodeHitRow({
    super.key,
    required this.hit,
    required this.now,
    required this.onTap,
    this.highlighted = false,
    this.compact = false,
  });

  final EpisodeHit hit;

  /// The clock the date is relative to.
  final DateTime now;
  final VoidCallback onTap;
  final bool highlighted;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final at = hit.episode.publishedAt;
    return EpisodeMenuRegion(
      podcast: hit.podcast,
      episode: hit.episode,
      child: SearchHitRow(
        leading: CoverImage(
          url: hit.episode.imageUrl ?? hit.podcast.imageUrl,
          size: _cover(compact),
          radius: BhcShapes.of(context).row,
        ),
        title: hit.episode.title,
        subtitle: [
          hit.podcast.title,
          if (at != null) relativeDate(l10n, locale, at, now),
        ].join(' · '),
        onTap: onTap,
        highlighted: highlighted,
        compact: compact,
      ),
    );
  }
}

/// An episode whose transcript matches (transcripts S3): cover, episode
/// title, "podcast · At 12:34" and the matching line. With a time, a trailing
/// play chip says what a tap does ("Play from 12:34"); without one (a static
/// transcript) a tap opens the episode.
class TranscriptHitRow extends StatelessWidget {
  const TranscriptHitRow({
    super.key,
    required this.hit,
    required this.onTap,
    this.highlighted = false,
    this.compact = false,
  });

  final TranscriptHit hit;
  final VoidCallback onTap;
  final bool highlighted;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final start = hit.start;
    final time = start == null ? null : formatDuration(start);
    return EpisodeMenuRegion(
      podcast: hit.podcast,
      episode: hit.episode,
      child: SearchHitRow(
        leading: CoverImage(
          url: hit.episode.imageUrl ?? hit.podcast.imageUrl,
          size: _cover(compact),
          radius: BhcShapes.of(context).row,
        ),
        title: hit.episode.title,
        subtitle: [
          hit.podcast.title,
          if (time != null) l10n.searchTranscriptAt(time),
        ].join(' · '),
        snippet: hit.snippet,
        trailing: time == null
            ? null
            : Padding(
                padding: const EdgeInsetsDirectional.only(start: BhcSpacing.sm),
                child: Tooltip(
                  message: l10n.searchTranscriptPlayFrom(time),
                  child: Semantics(
                    label: l10n.searchTranscriptPlayFrom(time),
                    excludeSemantics: true,
                    child: Icon(
                      Icons.play_circle_outline,
                      key: const ValueKey('search-transcript-play'),
                      color: BhcColors.of(context).muted,
                    ),
                  ),
                ),
              ),
        onTap: onTap,
        highlighted: highlighted,
        compact: compact,
      ),
    );
  }
}

/// A bookmark whose note matches: a bookmark icon, the note (or the episode),
/// "podcast · episode · time". [onTap] is null when the episode is not on
/// this device.
class BookmarkHitRow extends StatelessWidget {
  const BookmarkHitRow({
    super.key,
    required this.hit,
    required this.onTap,
    this.highlighted = false,
    this.compact = false,
  });

  final BookmarkHit hit;
  final VoidCallback? onTap;
  final bool highlighted;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final b = hit.bookmark;
    final note = b.note.trim();
    final episode = hit.episodeTitle;
    return SearchHitRow(
      leading: SizedBox.square(
        dimension: _cover(compact),
        child: Icon(Icons.bookmark_outline, color: colors.muted),
      ),
      title: note.isNotEmpty ? note : (episode ?? formatDuration(b.position)),
      subtitle: [
        if (hit.podcastTitle != null) hit.podcastTitle!,
        if (note.isNotEmpty && episode != null) episode,
        formatDuration(b.position),
      ].join(' · '),
      onTap: onTap,
      highlighted: highlighted,
      compact: compact,
    );
  }
}

/// A directory result in the compact form (the panel): cover, title, author;
/// the Search screen uses `SearchResultRow` with its Follow control.
class DiscoverHitRow extends StatelessWidget {
  const DiscoverHitRow({
    super.key,
    required this.result,
    required this.onTap,
    this.highlighted = false,
  });

  final SearchResult result;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) => SearchHitRow(
    leading: CoverImage(
      url: result.imageUrl,
      size: _cover(true),
      radius: BhcShapes.of(context).row,
    ),
    title: result.title,
    subtitle: result.author?.trim(),
    onTap: onTap,
    highlighted: highlighted,
    compact: true,
  );
}
