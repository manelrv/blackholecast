import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/plain_text.dart';
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';

/// One search result (S7): cover, title (display Medium), author, a one-line
/// plain-text description and, at the trailing edge, the Follow control.
/// Amber is not used: Follow is outlined, Following is a quiet filled label.
class SearchResultRow extends StatelessWidget {
  const SearchResultRow({
    super.key,
    required this.result,
    required this.following,
    required this.busy,
    required this.enabled,
    required this.onOpen,
    required this.onFollow,
    this.note,
    this.noteEmphasis,
  });

  final SearchResult result;

  /// Replaces the description line: why the podcast is suggested (Discover).
  /// The first [noteEmphasis] in it is set in bold.
  final String? note;
  final String? noteEmphasis;

  /// The user already follows this feed.
  final bool following;

  /// The Follow action of this row is running.
  final bool busy;

  /// False while another subscription is running.
  final bool enabled;

  final VoidCallback onOpen;
  final VoidCallback onFollow;

  /// [html] as one line of plain text; null when nothing is left.
  static String? oneLine(String? html) {
    if (html == null) return null;
    final text = plainTextFromHtml(html).replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? null : text;
  }

  static TextSpan _emphasized(String text, String? bold, TextStyle? style) {
    final at = bold == null || bold.isEmpty ? -1 : text.indexOf(bold);
    if (at < 0) return TextSpan(text: text, style: style);
    return TextSpan(
      style: style,
      children: [
        TextSpan(text: text.substring(0, at)),
        TextSpan(
          text: bold,
          style: const TextStyle(fontWeight: BhcType.label),
        ),
        TextSpan(text: text.substring(at + bold!.length)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final author = result.author?.trim();
    final description = oneLine(result.description);
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return InkWell(
      onTap: enabled ? onOpen : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BhcSpacing.edge,
          vertical: BhcSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            CoverImage(
              url: result.imageUrl,
              size: 56,
              radius: BhcShapes.of(context).row,
            ),
            const SizedBox(width: BhcSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    result.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontWeight: BhcType.medium,
                      fontSize: 15,
                      height: 1.25,
                    ),
                  ),
                  if (author != null && author.isNotEmpty)
                    Text(
                      author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  if (note != null)
                    Text.rich(
                      key: const ValueKey('discover-note'),
                      _emphasized(note!, noteEmphasis, muted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    )
                  else if (description != null)
                    Text(
                      description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                ],
              ),
            ),
            const SizedBox(width: BhcSpacing.md),
            _FollowControl(
              title: result.title,
              following: following,
              busy: busy,
              enabled: enabled,
              onFollow: onFollow,
            ),
          ],
        ),
      ),
    );
  }
}

class _FollowControl extends StatelessWidget {
  const _FollowControl({
    required this.title,
    required this.following,
    required this.busy,
    required this.enabled,
    required this.onFollow,
  });

  final String title;
  final bool following;
  final bool busy;
  final bool enabled;
  final VoidCallback onFollow;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (following) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          // Capped at 24 so the ends stay as designed when large text makes
          // the pill taller than 48.
          borderRadius: BorderRadius.circular(
            math.min(BhcShapes.of(context).pill, BhcSpacing.xl),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.lg,
            vertical: BhcSpacing.sm,
          ),
          child: Text(
            l10n.searchFollowing,
            style: theme.textTheme.labelLarge?.copyWith(
              color: BhcColors.of(context).muted,
            ),
          ),
        ),
      );
    }
    if (busy) {
      return const SizedBox.square(
        dimension: BhcSpacing.touch,
        child: Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return OutlinedButton(
      onPressed: enabled ? onFollow : null,
      // Named after the podcast for a screen reader.
      child: Semantics(
        label: l10n.searchFollowTitle(title),
        excludeSemantics: true,
        child: Text(l10n.searchFollow),
      ),
    );
  }
}

/// Placeholder rows while a search runs: static shapes (nothing animates, so
/// reduced motion needs no special case), hidden from screen readers except
/// for one "Searching…" label.
class SearchSkeleton extends StatelessWidget {
  const SearchSkeleton({super.key, this.rows = 5});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fill = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget bar(double width, double height) => DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(BhcShapes.of(context).small),
      ),
      child: SizedBox(width: width, height: height),
    );
    return Semantics(
      label: l10n.searchLoading,
      liveRegion: true,
      child: ExcludeSemantics(
        child: Column(
          children: [
            for (var i = 0; i < rows; i++)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BhcSpacing.edge,
                  vertical: BhcSpacing.md,
                ),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(
                          BhcShapes.of(context).row,
                        ),
                      ),
                      child: const SizedBox.square(dimension: 56),
                    ),
                    const SizedBox(width: BhcSpacing.lg),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          bar(160, 14),
                          const SizedBox(height: BhcSpacing.sm),
                          bar(100, 10),
                          const SizedBox(height: BhcSpacing.sm),
                          bar(200, 10),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
