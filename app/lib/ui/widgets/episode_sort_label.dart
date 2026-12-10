import '../../domain/episode_list.dart';
import '../../l10n/generated/app_localizations.dart';

/// The name of an episode order in the sort menus and in Settings.
String episodeSortLabel(AppLocalizations l10n, EpisodeSort sort) =>
    switch (sort) {
      EpisodeSort.newest => l10n.sortNewestFirst,
      EpisodeSort.oldest => l10n.sortOldestFirst,
      EpisodeSort.longest => l10n.smartListSortLongest,
      EpisodeSort.shortest => l10n.smartListSortShortest,
    };
