/// "Para ti" (D22 phase 4, T5): candidates ranked on the device by what they
/// share with the podcasts the user follows. Nothing leaves the device and
/// every row says why it is there.
library;

import 'discover.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// Why a podcast is suggested.
sealed class ForYouReason {
  const ForYouReason();
}

/// It shares [categories] (the names, in the followed podcast's spelling)
/// with the followed [followed]; [language] is set only when both have the
/// same language.
class BecauseYouFollow extends ForYouReason {
  const BecauseYouFollow(this.followed, this.categories, this.language);

  final Podcast followed;
  final List<String> categories;
  final String? language;
}

/// The creator of [from] (a followed podcast) recommends it (`podcast:podroll`).
class RecommendedBy extends ForYouReason {
  const RecommendedBy(this.from);

  final Podcast from;
}

class ForYouEntry {
  const ForYouEntry(this.podcast, this.reason);

  final DiscoverPodcast podcast;
  final ForYouReason reason;
}

/// A podcast the creator of [from] recommends.
class PodrollCandidate {
  const PodrollCandidate({required this.from, required this.podcast});

  final Podcast from;
  final DiscoverPodcast podcast;
}

/// The primary language subtag of [tag] in lower case (`en-US` is `en`); null
/// for no tag.
String? primaryLanguage(String? tag) {
  final text = tag?.trim().toLowerCase();
  if (text == null || text.isEmpty) return null;
  return text.split(RegExp(r'[-_]')).first;
}

/// The words a category name matches by: the whole name and its parts around
/// `-`, `&` and `/` (the directory spells a subcategory `Arts-Books` and a
/// feed `Society & Culture`).
Set<String> _categoryKeys(String name) {
  final whole = name.trim().toLowerCase();
  return {
    whole,
    ...whole
        .split(RegExp(r'[-&/]'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty),
  };
}

/// Up to [limit] suggestions from [trending] and [podroll], never a podcast
/// of [subscriptions]. [categoriesByFeed] holds the category names of each
/// subscription by normalized feed URL.
///
/// A recommendation of a followed creator comes first (the creator chose it)
/// and needs no match. A trending podcast needs at least one category in
/// common with a subscription: language alone is no reason. Then the most
/// shared categories first, then the trend score.
List<ForYouEntry> rankForYou({
  required List<Podcast> subscriptions,
  required Map<Uri, List<String>> categoriesByFeed,
  required List<DiscoverPodcast> trending,
  required List<PodrollCandidate> podroll,
  int limit = 8,
}) {
  final followed = {for (final p in subscriptions) normalizeFeedUrl(p.feedUrl)};
  final seen = <Uri>{...followed};
  final recommended = <ForYouEntry>[];
  for (final c in podroll) {
    if (seen.add(normalizeFeedUrl(c.podcast.feedUrl))) {
      recommended.add(ForYouEntry(c.podcast, RecommendedBy(c.from)));
    }
  }

  final scored = <({ForYouEntry entry, int shared, num score})>[];
  for (final candidate in trending) {
    final feed = normalizeFeedUrl(candidate.feedUrl);
    if (seen.contains(feed)) continue;
    final keys = {
      for (final c in candidate.categories) ..._categoryKeys(c.name),
    };
    BecauseYouFollow? best;
    for (final sub in subscriptions) {
      final names = categoriesByFeed[normalizeFeedUrl(sub.feedUrl)] ?? const [];
      final shared = [
        for (final n in names)
          if (_categoryKeys(n).any(keys.contains)) n,
      ];
      if (shared.isEmpty) continue;
      final language = primaryLanguage(sub.language);
      final sameLanguage =
          language != null && language == primaryLanguage(candidate.language);
      final reason = BecauseYouFollow(
        sub,
        shared,
        sameLanguage ? language : null,
      );
      if (best == null ||
          shared.length > best.categories.length ||
          (shared.length == best.categories.length &&
              sameLanguage &&
              best.language == null)) {
        best = reason;
      }
    }
    if (best == null) continue;
    seen.add(feed);
    scored.add((
      entry: ForYouEntry(candidate, best),
      shared: best.categories.length,
      score: candidate.trendScore ?? 0,
    ));
  }
  scored.sort((a, b) {
    final byShared = b.shared.compareTo(a.shared);
    return byShared != 0 ? byShared : b.score.compareTo(a.score);
  });
  return [...recommended, for (final s in scored) s.entry].take(limit).toList();
}
