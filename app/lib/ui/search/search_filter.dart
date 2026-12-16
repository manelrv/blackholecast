import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_tokens.dart';

/// The quick filters of the search by type (S4.1.2 of
/// `odd/tasks/live-radio.md`: All · Podcasts · Episodes · Radio), under the
/// field of the Search screen and in the desktop panel. [all] shows the groups
/// in order, each cut to its first results; any other filter shows only its
/// kind, without that limit.
///
/// [podcasts] shows two groups: Following (the followed podcasts) and then
/// Discover new (the directory). Transcript matches show under [all] and
/// [episodes] (they are episodes found by what is said in them). Bookmarks are
/// moments inside an episode, so they show under [all] and [episodes]; the
/// link card shows under every filter (it is the one result of a pasted
/// link).
enum SearchFilter {
  all,
  podcasts,
  episodes,
  radio;

  bool get showsPodcasts => this == all || this == podcasts;
  bool get showsEpisodes => this == all || this == episodes;

  /// "In transcripts" (transcripts S3) belongs to [all] and [episodes].
  bool get showsTranscripts => this == all || this == episodes;
  bool get showsBookmarks => this == all || this == episodes;

  /// The directory group ("Discover new") belongs to the podcasts.
  bool get showsDiscover => this == all || this == podcasts;

  /// Radio stations (live radio, S4.1) show under [all] and [radio].
  bool get showsRadio => this == all || this == radio;

  /// Actions (T3, S6) show under All only.
  bool get showsActions => this == all;

  String label(AppLocalizations l10n) => switch (this) {
    all => l10n.searchFilterAll,
    podcasts => l10n.searchFilterPodcasts,
    episodes => l10n.searchFilterEpisodes,
    radio => l10n.searchFilterRadio,
  };
}

/// The filter chosen last. Kept for the session only (not stored, so there is
/// no older value to map), shared by the Search screen and the desktop panel.
final searchFilterProvider =
    NotifierProvider<SearchFilterNotifier, SearchFilter>(
      SearchFilterNotifier.new,
    );

class SearchFilterNotifier extends Notifier<SearchFilter> {
  @override
  SearchFilter build() => SearchFilter.all;

  void choose(SearchFilter filter) => state = filter;
}

/// The row of filter chips: All · Podcasts · Episodes · Radio.
class SearchFilterChips extends ConsumerWidget {
  const SearchFilterChips({
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
  });

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(searchFilterProvider);
    return Semantics(
      container: true,
      label: l10n.searchFiltersLabel,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(
          children: [
            for (final filter in SearchFilter.values) ...[
              ChoiceChip(
                key: ValueKey('search-filter-${filter.name}'),
                label: Text(filter.label(l10n)),
                selected: filter == current,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) =>
                    ref.read(searchFilterProvider.notifier).choose(filter),
              ),
              const SizedBox(width: BhcSpacing.sm),
            ],
          ],
        ),
      ),
    );
  }
}
