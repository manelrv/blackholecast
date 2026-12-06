import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/hairline_rule.dart';
import '../widgets/sort_menu_button.dart';

/// Editorial filter tabs (text, the selected one in the text colour with an
/// underline, a hairline below) and, at the end, the filter menu (only Show
/// archived; a filter icon is for filters). Under them the shared "Sort: X"
/// control picks the order. While Show archived is on the tabs give way to a
/// quiet heading.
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
                    : _FadingTabs(
                        key: const ValueKey('episode-tabs'),
                        children: [
                          for (final f in EpisodeFilter.values)
                            _Tab(
                              key: ValueKey('tab-${f.name}'),
                              label: _label(l10n, f),
                              selected: f == filter,
                              last: f == EpisodeFilter.values.last,
                              onTap: () => onFilter(f),
                            ),
                        ],
                      ),
              ),
              PopupMenuButton<bool>(
                key: const ValueKey('episode-filter-menu'),
                tooltip: l10n.podcastFilterMenu,
                icon: Icon(
                  Icons.filter_list,
                  color: showArchived ? colors.text : colors.muted,
                ),
                onSelected: (_) => onShowArchived(!showArchived),
                itemBuilder: (_) => [
                  CheckedPopupMenuItem<bool>(
                    value: true,
                    checked: showArchived,
                    child: Text(l10n.podcastShowArchived),
                  ),
                ],
              ),
            ],
          ),
        ),
        const HairlineRule(),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: BhcSpacing.edge),
            child: SortMenuButton<EpisodeSort>(
              key: const ValueKey('episode-sort'),
              options: EpisodeSort.values,
              selected: sort,
              label: (s) => switch (s) {
                EpisodeSort.newest => l10n.sortNewestFirst,
                EpisodeSort.oldest => l10n.sortOldestFirst,
                EpisodeSort.longest => l10n.smartListSortLongest,
                EpisodeSort.shortest => l10n.smartListSortShortest,
              },
              onSelected: onSort,
            ),
          ),
        ),
      ],
    );
  }
}

/// The tabs in a horizontal scroll that only scrolls when they do not fit; a
/// fade at the end edge shows there is more while some are out of view.
class _FadingTabs extends StatefulWidget {
  const _FadingTabs({super.key, required this.children});

  final List<Widget> children;

  @override
  State<_FadingTabs> createState() => _FadingTabsState();
}

class _FadingTabsState extends State<_FadingTabs> {
  bool _more = false;

  bool _update(ScrollMetrics m) {
    final more = m.extentAfter > 0.5;
    if (more != _more) setState(() => _more = more);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).scaffoldBackgroundColor;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _update(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _update(n.metrics),
        child: Stack(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: widget.children),
            ),
            if (_more)
              PositionedDirectional(
                end: 0,
                top: 0,
                bottom: 0,
                width: 32,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('tabs-fade'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: [background.withAlpha(0), background],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.label,
    required this.selected,
    required this.last,
    required this.onTap,
  });

  final String label;
  final bool selected;

  /// The last tab has no gap after it, so the row is as short as it can be.
  final bool last;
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
          margin: EdgeInsetsDirectional.only(end: last ? 0 : BhcSpacing.md),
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
