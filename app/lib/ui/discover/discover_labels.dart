import '../../domain/discover.dart';
import '../../domain/discover_ranking.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../widgets/language_names.dart';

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

/// The directory's category name for a chip ("Arts-Books" reads "Arts · Books").
String discoverCategoryName(String name) => name.replaceAll('-', ' · ');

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
        ...categories.take(2),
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
