import 'package:material_ui/material_ui.dart';

import '../../domain/discover.dart';
import '../../domain/discover_ranking.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../discover/discover_labels.dart';
import '../search/search_rows.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/group_label.dart';

/// Rows per shelf in the panel (the full shelves are on the Search tab).
const int discoverPanelRows = 3;

/// What the panel shows before typing: the first rows of "For you" and of
/// "Trending" that the user does not follow, a podcast once (For you wins).
class DiscoverPanelRows {
  const DiscoverPanelRows(this.forYou, this.trending);

  factory DiscoverPanelRows.of(DiscoverState state, Set<Uri> followed) {
    if (!state.available) return const DiscoverPanelRows([], []);
    final forYou = unfollowedForYou(
      state.forYou,
      followed,
    ).take(discoverPanelRows).toList();
    // A podcast once across both shelves (For you wins).
    final trending = unfollowedPodcasts(
      state.trending?.value ?? const <DiscoverPodcast>[],
      {
        ...followed,
        for (final e in forYou) normalizeFeedUrl(e.podcast.feedUrl),
      },
    ).take(discoverPanelRows).toList();
    return DiscoverPanelRows(forYou, trending);
  }

  final List<ForYouEntry> forYou;
  final List<DiscoverPodcast> trending;

  bool get isEmpty => forYou.isEmpty && trending.isEmpty;

  /// The podcasts in the order the keyboard walks them.
  List<DiscoverPodcast> get podcasts => [
    for (final e in forYou) e.podcast,
    ...trending,
  ];
}

/// The desktop panel under the top bar's empty field: compact "For you" and
/// "Trending" rows from the same Discover controller as the Search tab. The
/// bar owns the keyboard and passes the [highlight] (an index into
/// [DiscoverPanelRows.podcasts]; -1 for none).
class DiscoverPanel extends StatelessWidget {
  const DiscoverPanel({
    super.key,
    required this.rows,
    required this.highlight,
    required this.onActivate,
  });

  final DiscoverPanelRows rows;
  final int highlight;
  final ValueChanged<DiscoverPodcast> onActivate;

  Widget _label(String text, String id) => GroupLabel(
    text,
    key: ValueKey('discover-panel-group-$id'),
    padding: const EdgeInsets.fromLTRB(
      BhcSpacing.md,
      BhcSpacing.md,
      BhcSpacing.md,
      BhcSpacing.xs,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    var index = 0;
    Widget row(String shelf, DiscoverPodcast p, {String? subtitle}) {
      final i = index++;
      return SearchHitRow(
        key: ValueKey('discover-panel-$shelf-${p.feedUrl}'),
        leading: CoverImage(
          url: p.imageUrl,
          size: 40,
          radius: BhcShapes.of(context).row,
        ),
        title: p.title,
        subtitle: subtitle,
        compact: true,
        highlighted: i == highlight,
        onTap: () => onActivate(p),
      );
    }

    return Material(
      key: const ValueKey('discover-panel'),
      elevation: 8,
      color: theme.colorScheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: BhcShapes.of(context).border(
        BhcShapes.of(context).card,
        side: BorderSide(
          color: BhcColors.of(context).hairline,
          width: BhcStroke.hairline,
        ),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: BhcSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rows.forYou.isNotEmpty) ...[
              _label(l10n.discoverForYou, 'for-you'),
              for (final e in rows.forYou)
                row(
                  'for-you',
                  e.podcast,
                  subtitle: discoverReasonLine(l10n, e.reason).text,
                ),
            ],
            if (rows.trending.isNotEmpty) ...[
              _label(l10n.discoverTrending, 'trending'),
              for (final p in rows.trending)
                row('trending', p, subtitle: p.author?.trim()),
            ],
          ],
        ),
      ),
    );
  }
}
