import '../../domain/discover.dart';
import '../../domain/discover_categories.dart';
import '../../domain/discover_ranking.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';

import 'package:material_ui/material_ui.dart' show IconData, Icons;

import '../../l10n/generated/app_localizations.dart';
import '../widgets/language_names.dart';
import 'category_names.dart';

/// How a language is named: in its own language when known, else the code in
/// capitals.
String discoverLanguageName(String code) =>
    languageEndonyms[code] ?? code.toUpperCase();

/// A short age: "5 min", "3 h", "2 days". Under a minute reads "1 min".
String discoverAge(AppLocalizations l10n, Duration age) {
  if (age < const Duration(hours: 1)) {
    return l10n.discoverAgeMinutes(age.inMinutes < 1 ? 1 : age.inMinutes);
  }
  if (age < const Duration(days: 1)) return l10n.discoverAgeHours(age.inHours);
  return l10n.discoverAgeDays(age.inDays);
}

/// The directory's category name as shown in the app's language: "Arts-Books"
/// reads "Arts · Books" in English and "Artes · Libros" in Spanish. A top-level
/// category reads as its Discover grid tile ([discoverRootName]); a name the
/// app has no translation for stays as the directory spells it. Only for
/// display: matching uses the canonical name.
String discoverCategoryName(AppLocalizations l10n, String name) =>
    localizedCategoryName(
      name,
      l10n.localeName,
      rootName: (level) {
        final lower = level.trim().toLowerCase();
        for (final c in DiscoverRootCategory.values) {
          if (c.name.toLowerCase() == lower) return discoverRootName(l10n, c);
        }
        return null;
      },
    );

/// Why a "For you" row is there, as the line under it, and the name inside it
/// that is set in bold.
({String text, String emphasis}) discoverReasonLine(
  AppLocalizations l10n,
  ForYouReason reason,
) => switch (reason) {
  BecauseYouFollow(:final followed, :final categories, :final language) => (
    text: l10n.discoverBecauseYouFollow(
      followed.title,
      [
        for (final c in categories.take(2)) discoverCategoryName(l10n, c),
        if (language != null) discoverLanguageName(language),
      ].join(', '),
    ),
    emphasis: followed.title,
  ),
  RecommendedBy(:final from) => (
    text: l10n.discoverRecommendedBy(from.title),
    emphasis: from.title,
  ),
};

/// The podcasts of [entries] the user does not follow, each feed once (the
/// first listing wins: a directory can list one feed under URLs that differ in
/// case or the default port, inbox I43).
List<ForYouEntry> unfollowedForYou(
  Iterable<ForYouEntry> entries,
  Set<Uri> followed,
) {
  final seen = {...followed};
  return [
    for (final e in entries)
      if (seen.add(normalizeFeedUrl(e.podcast.feedUrl))) e,
  ];
}

/// The podcasts of [podcasts] the user does not follow, each feed once (as
/// [unfollowedForYou]).
List<DiscoverPodcast> unfollowedPodcasts(
  Iterable<DiscoverPodcast> podcasts,
  Set<Uri> followed,
) {
  final seen = {...followed};
  return [
    for (final p in podcasts)
      if (seen.add(normalizeFeedUrl(p.feedUrl))) p,
  ];
}

/// A directory podcast as a search result, to open or follow it the way a
/// search result is.
SearchResult discoverResult(DiscoverPodcast p) => SearchResult(
  feedUrl: p.feedUrl,
  title: p.title,
  author: p.author,
  imageUrl: p.imageUrl,
  language: p.language,
  source: SearchSource.server,
);

/// The followed podcast with [feedUrl] among [subscriptions], else null.
Podcast? followedPodcast(Iterable<Podcast> subscriptions, Uri feedUrl) {
  final feed = normalizeFeedUrl(feedUrl);
  for (final p in subscriptions) {
    if (normalizeFeedUrl(p.feedUrl) == feed) return p;
  }
  return null;
}

/// The name of a bundled top-level category in the app's language.
String discoverRootName(AppLocalizations l10n, DiscoverRootCategory category) =>
    switch (category) {
      DiscoverRootCategory.history => l10n.discoverRootHistory,
      DiscoverRootCategory.science => l10n.discoverRootScience,
      DiscoverRootCategory.society => l10n.discoverRootSociety,
      DiscoverRootCategory.technology => l10n.discoverRootTechnology,
      DiscoverRootCategory.arts => l10n.discoverRootArts,
      DiscoverRootCategory.comedy => l10n.discoverRootComedy,
      DiscoverRootCategory.sports => l10n.discoverRootSports,
      DiscoverRootCategory.education => l10n.discoverRootEducation,
      DiscoverRootCategory.fiction => l10n.discoverRootFiction,
      DiscoverRootCategory.government => l10n.discoverRootGovernment,
      DiscoverRootCategory.music => l10n.discoverRootMusic,
      DiscoverRootCategory.business => l10n.discoverRootBusiness,
      DiscoverRootCategory.health => l10n.discoverRootHealth,
      DiscoverRootCategory.leisure => l10n.discoverRootLeisure,
      DiscoverRootCategory.news => l10n.discoverRootNews,
      DiscoverRootCategory.trueCrime => l10n.discoverRootTrueCrime,
      DiscoverRootCategory.tvFilm => l10n.discoverRootTvFilm,
    };

/// The icon of a bundled category tile.
IconData discoverRootIcon(DiscoverRootCategory category) => switch (category) {
  DiscoverRootCategory.history => Icons.account_balance_outlined,
  DiscoverRootCategory.science => Icons.science_outlined,
  DiscoverRootCategory.society => Icons.groups_outlined,
  DiscoverRootCategory.technology => Icons.memory_outlined,
  DiscoverRootCategory.arts => Icons.palette_outlined,
  DiscoverRootCategory.comedy => Icons.sentiment_very_satisfied_outlined,
  DiscoverRootCategory.sports => Icons.sports_soccer_outlined,
  DiscoverRootCategory.education => Icons.school_outlined,
  DiscoverRootCategory.fiction => Icons.auto_stories_outlined,
  DiscoverRootCategory.government => Icons.gavel_outlined,
  DiscoverRootCategory.music => Icons.music_note_outlined,
  DiscoverRootCategory.business => Icons.work_outline,
  DiscoverRootCategory.health => Icons.favorite_border,
  DiscoverRootCategory.leisure => Icons.beach_access_outlined,
  DiscoverRootCategory.news => Icons.newspaper_outlined,
  DiscoverRootCategory.trueCrime => Icons.search,
  DiscoverRootCategory.tvFilm => Icons.movie_outlined,
};
