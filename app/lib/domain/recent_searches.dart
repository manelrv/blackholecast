/// The last searches the user made on the Search tab (S7), kept on the device
/// only: never synced, never sent anywhere.
///
/// Privacy: only podcast-name searches are kept. Text that looks like a URL is
/// never stored, because a private feed URL can carry a token. Pure Dart: the
/// stored implementation lives behind `recentSearchesRepositoryProvider`.
library;

/// How many recent searches are kept.
const maxRecentSearches = 5;

/// True when [input] has a scheme, or looks like `host.tld/path` (a dot, no
/// spaces); anything else is a search. The Search tab decides between adding a
/// feed and searching with this, and recent searches use it to refuse URLs.
bool looksLikeFeedUrl(String input) {
  final text = input.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return false;
  return RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(text) ||
      RegExp(r'^[^/.]+(\.[^/.]+)+(/|$)').hasMatch(text);
}

/// [recents] (most recent first) with [query] put first: trimmed, a repeat
/// ignoring case replaces the older one, at most [maxRecentSearches] are kept.
/// Empty text and URLs leave [recents] as they are.
List<String> withRecentSearch(List<String> recents, String query) {
  final text = query.trim();
  if (text.isEmpty || looksLikeFeedUrl(text)) return recents;
  final key = text.toLowerCase();
  return [
    text,
    for (final r in recents)
      if (r.toLowerCase() != key) r,
  ].take(maxRecentSearches).toList();
}

/// [recents] without [query] (compared ignoring case).
List<String> withoutRecentSearch(List<String> recents, String query) {
  final key = query.trim().toLowerCase();
  return [
    for (final r in recents)
      if (r.toLowerCase() != key) r,
  ];
}

/// Where the recent searches are kept.
abstract interface class RecentSearchesRepository {
  /// The searches, most recent first; emits on listen and after every change.
  Stream<List<String>> watch();

  /// Records [query] (see [withRecentSearch]).
  Future<void> add(String query);

  /// Forgets [query].
  Future<void> remove(String query);

  /// Forgets all of them.
  Future<void> clear();
}
