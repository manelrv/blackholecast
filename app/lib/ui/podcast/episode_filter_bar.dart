import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/hairline_rule.dart';

/// Editorial filter tabs (text, the selected one in the text colour with an
/// underline, a hairline below) and, at the end, the filter menu with Show
/// archived and the sort direction. While Show archived is on the tabs give
/// way to a quiet heading.
class EpisodeFilterBar extends StatelessWidget {
  const EpisodeFilterBar({
    super.key,
    required this.filter,
    required this.unplayed,
    required this.showArchived,
    required this.sort,
    required this.onFilter,
    required this.onShowArchived,
    required this.onSort,
  });

  final EpisodeFilter filter;
  final int unplayed;
  final bool showArchived;

  /// The direction in effect (the podcast's default until one is chosen).
  final EpisodeSort sort;
  final ValueChanged<EpisodeFilter> onFilter;
  final ValueChanged<bool> onShowArchived;
  final ValueChanged<EpisodeSort> onSort;

  String _label(AppLocalizations l10n, EpisodeFilter f) => switch (f) {
    EpisodeFilter.unplayed => l10n.podcastTabUnplayed(unplayed),
    EpisodeFilter.inProgress => l10n.podcastTabInProgress,
    EpisodeFilter.downloaded => l10n.podcastTabDownloaded,
    EpisodeFilter.all => l10n.podcastTabAll,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: BhcSpacing.edge,
            end: BhcSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: showArchived
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Text(
                          l10n.podcastArchivedHeading,
                          key: const ValueKey('archived-heading'),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final f in EpisodeFilter.values)
                              _Tab(
                                key: ValueKey('tab-${f.name}'),
                                label: _label(l10n, f),
                                selected: f == filter,
                                onTap: () => onFilter(f),
                              ),
                          ],
                        ),
                      ),
              ),
              PopupMenuButton<Object>(
                key: const ValueKey('episode-filter-menu'),
                tooltip: l10n.podcastFilterMenu,
                icon: Icon(
                  Icons.tune,
                  color: showArchived ? colors.text : colors.muted,
                ),
                onSelected: (value) {
                  if (value is EpisodeSort) {
                    onSort(value);
                  } else {
                    onShowArchived(!showArchived);
                  }
                },
                itemBuilder: (_) => [
                  CheckedPopupMenuItem<Object>(
                    value: #archived,
                    checked: showArchived,
                    child: Text(l10n.podcastShowArchived),
                  ),
                  const PopupMenuDivider(),
                  CheckedPopupMenuItem<Object>(
                    value: EpisodeSort.newest,
                    checked: sort == EpisodeSort.newest,
                    child: Text(l10n.podcastSortNewest),
                  ),
                  CheckedPopupMenuItem<Object>(
                    value: EpisodeSort.oldest,
                    checked: sort == EpisodeSort.oldest,
                    child: Text(l10n.podcastSortOldest),
                  ),
                ],
              ),
            ],
          ),
        ),
        const HairlineRule(),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final style = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: selected ? colors.text : colors.muted);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          margin: const EdgeInsetsDirectional.only(end: BhcSpacing.lg),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? colors.text : const Color(0x00000000),
                width: 2,
              ),
            ),
          ),
          child: Text(label, style: style),
        ),
      ),
    );
  }
}
