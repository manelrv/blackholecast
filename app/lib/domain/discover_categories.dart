/// The top-level categories Discover offers as its body (design
/// `design/discover-home/02-explorar-primero.html`): bundled with the app so
/// the grid never depends on the directory answering.
///
/// [id] is the Podcast Index category id the trending ask filters by (`cat`),
/// from the podcast namespace `categories.json`
/// (https://github.com/Podcastindex-org/podcast-namespace/blob/main/categories.json),
/// which lists each word of a name apart and has no id of its own for a
/// category that is only the sum of two ("Health & Fitness" is Health 29,
/// Fitness 30). Where there are two words, the first one is used. [name] is
/// the canonical English name (Apple's top-level names, as the feeds spell
/// them): the identity used to find the categories the user's feeds name; what
/// the user reads is in the ARB files.
///
/// Kids & Family (36) and Religion & Spirituality (60-66) are not here on
/// purpose: the server leaves both out of every trending ask (`notcat`, D38 in
/// `docs/product-spec.md`), so their tiles would always open an empty list.
///
/// The order is the default order of the grid; the UI moves the categories of
/// the user's own podcasts to the front.
enum DiscoverRootCategory {
  history(28, 'History'),
  science(67, 'Science'),
  society(77, 'Society & Culture'),
  technology(102, 'Technology'),
  arts(1, 'Arts'),
  comedy(16, 'Comedy'),
  sports(86, 'Sports'),
  education(20, 'Education'),
  fiction(26, 'Fiction'),
  government(58, 'Government'),
  music(53, 'Music'),
  business(9, 'Business'),
  health(29, 'Health & Fitness'),
  leisure(42, 'Leisure'),
  news(55, 'News'),
  trueCrime(103, 'True Crime'),
  tvFilm(104, 'TV & Film');

  const DiscoverRootCategory(this.id, this.name);

  /// The Podcast Index category id (the `cat` of the trending ask).
  final int id;

  /// The canonical English name.
  final String name;

  /// Whether one of [feedCategories] (the category names of a feed: "History",
  /// "Arts-Books", "Health & Fitness") belongs to this category.
  bool matchesAny(Iterable<String> feedCategories) {
    final mine = name.toLowerCase();
    return feedCategories.any((c) {
      final lower = c.toLowerCase();
      return lower == mine || lower.split('-').contains(mine);
    });
  }
}

/// [DiscoverRootCategory.values] with the ones [followedFeedCategories] name
/// first (each group in the default order).
List<DiscoverRootCategory> discoverRootCategoriesFor(
  Iterable<Iterable<String>> followedFeedCategories,
) {
  final mine = [
    for (final c in DiscoverRootCategory.values)
      if (followedFeedCategories.any(c.matchesAny)) c,
  ];
  return [
    ...mine,
    for (final c in DiscoverRootCategory.values)
      if (!mine.contains(c)) c,
  ];
}
