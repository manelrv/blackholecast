import '../../domain/discover.dart';
import '../../domain/discover_ranking.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';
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

/// The directory's category name as shown in [languageCode] (`en`, `es`, `ca`):
/// "Arts-Books" reads "Arts · Books" in English and "Artes · Libros" in
/// Spanish; a name the app has no translation for stays as the directory
/// spells it. Only for display: matching uses the canonical name.
String discoverCategoryName(String name, String languageCode) =>
    localizedCategoryName(name, languageCode);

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
        for (final c in categories.take(2))
          discoverCategoryName(c, l10n.localeName),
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
