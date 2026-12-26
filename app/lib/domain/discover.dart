/// Discover (D22 phase 4, T5): the shelves of the Search tab before typing.
/// What the directory says (trending, new shows, categories, a podcast by GUID, the
/// podcasts of a person) and the device cache that keeps it.
///
/// Pure Dart: the HTTP client and the stored cache live in `data/`.
library;

import 'dart:async';
import 'dart:convert';

import 'search_repository.dart' show SearchErrorKind, SearchException;

/// How long trending stays in the cache (served offline up to this age).
const discoverTrendingTtl = Duration(hours: 24);

/// Opening Discover asks trending again when the cached copy is older.
const discoverTrendingRefreshAfter = Duration(hours: 1);

/// How long the category list stays in the cache.
const discoverCategoriesTtl = Duration(days: 7);

/// How long a podcast resolved by GUID stays in the cache.
const discoverGuidTtl = Duration(days: 7);

class DiscoverCategory {
  const DiscoverCategory(this.id, this.name);

  final int id;
  final String name;

  Map<String, Object?> toJson() => {'id': id, 'name': name};

  static DiscoverCategory? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    return id is int && name is String ? DiscoverCategory(id, name) : null;
  }
}

/// A podcast of the directory.
class DiscoverPodcast {
  const DiscoverPodcast({
    required this.feedUrl,
    required this.title,
    this.author,
    this.imageUrl,
    this.language,
    this.categories = const [],
    this.podcastGuid,
    this.trendScore,
  });

  /// Always http or https.
  final Uri feedUrl;
  final String title;
  final String? author;
  final Uri? imageUrl;

  /// A BCP-47 tag as the directory has it (`es`, `en-us`).
  final String? language;
  final List<DiscoverCategory> categories;
  final String? podcastGuid;

  /// Only on trending results.
  final num? trendScore;

  Map<String, Object?> toJson() => {
    'feedUrl': feedUrl.toString(),
    'title': title,
    'author': author,
    'imageUrl': imageUrl?.toString(),
    'language': language,
    'categories': [for (final c in categories) c.toJson()],
    'podcastGuid': podcastGuid,
    'trendScore': trendScore,
  };

  static DiscoverPodcast? fromJson(Object? json) {
    if (json is! Map) return null;
    final feed = json['feedUrl'];
    final title = json['title'];
    if (feed is! String || title is! String) return null;
    final feedUrl = Uri.tryParse(feed);
    if (feedUrl == null) return null;
    final image = json['imageUrl'];
    final score = json['trendScore'];
    final categories = json['categories'];
    return DiscoverPodcast(
      feedUrl: feedUrl,
      title: title,
      author: json['author'] as String?,
      imageUrl: image is String ? Uri.tryParse(image) : null,
      language: json['language'] as String?,
      categories: [
        if (categories is List)
          for (final c in categories) ?DiscoverCategory.fromJson(c),
      ],
      podcastGuid: json['podcastGuid'] as String?,
      trendScore: score is num ? score : null,
    );
  }
}

/// A value read from the directory at [fetchedAt] (the device's clock).
class Cached<T> {
  const Cached(this.value, this.fetchedAt);

  final T value;
  final DateTime fetchedAt;
}

/// The directory behind our server. Every method throws
/// [SearchException] on failure.
abstract interface class DiscoverApi {
  /// Trending podcasts in [languages] (empty: any) and [category] (null: any).
  Future<List<DiscoverPodcast>> trending({
    required List<String> languages,
    int? category,
    int max = 30,
  });

  Future<List<DiscoverCategory>> categories();

  /// Home's first-run list in [language] (one subtag; null: any): the
  /// curated podcasts first, then the filtered trending.
  Future<List<DiscoverPodcast>> homeSuggestions({
    String? language,
    int max = 8,
  });

  /// The newest podcasts of the directory in [languages] (empty: any).
  Future<List<DiscoverPodcast>> newShows({
    required List<String> languages,
    int max = 30,
  });

  /// The podcast with this Podcasting 2.0 GUID; null when it is unknown.
  Future<DiscoverPodcast?> byGuid(String guid);

  /// The podcasts [name] is credited in, found by name.
  Future<List<DiscoverPodcast>> byPerson(String name);
}

/// Where the device keeps the cache: text by key.
abstract interface class DiscoverCacheStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// [DiscoverApi] for a build without a server: every call fails as
/// not configured.
class UnconfiguredDiscoverApi implements DiscoverApi {
  const UnconfiguredDiscoverApi();

  static Never _fail() => throw const SearchException(
    SearchErrorKind.notConfigured,
    'no server is configured',
  );

  @override
  Future<List<DiscoverPodcast>> trending({
    required List<String> languages,
    int? category,
    int max = 30,
  }) async => _fail();

  @override
  Future<List<DiscoverCategory>> categories() async => _fail();

  @override
  Future<List<DiscoverPodcast>> homeSuggestions({
    String? language,
    int max = 8,
  }) async => _fail();

  @override
  Future<List<DiscoverPodcast>> newShows({
    required List<String> languages,
    int max = 30,
  }) async => _fail();

  @override
  Future<DiscoverPodcast?> byGuid(String guid) async => _fail();

  @override
  Future<List<DiscoverPodcast>> byPerson(String name) async => _fail();
}

/// The directory plus its device cache. Reading the cache never touches the
/// network, so Discover shows what it has at once and refreshes after; a
/// failed fetch never loses what is cached.
class DiscoverRepository {
  DiscoverRepository({
    required this._api,
    required this._cache,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final DiscoverApi _api;
  final DiscoverCacheStore _cache;
  final DateTime Function() _now;
  final _guidInFlight = <String, Future<DiscoverPodcast?>>{};

  /// The age of [fetchedAt] now.
  Duration age(DateTime fetchedAt) => _now().difference(fetchedAt);

  static List<String> _sorted(List<String> languages) =>
      [for (final l in languages) l.trim().toLowerCase()]..sort();

  static String _trendingKey(List<String> languages, int? category) =>
      'trending|${_sorted(languages).join(',')}|${category ?? ''}';

  static String _newShowsKey(List<String> languages) =>
      'newshows|${_sorted(languages).join(',')}';

  static String _homeKey(String? language) =>
      'home|${language?.trim().toLowerCase() ?? ''}';

  static const _categoriesKey = 'categories';
  static String _guidKey(String guid) => 'guid|$guid';

  /// The cached trending for this selection; null when there is none or it is
  /// older than 24 h.
  Future<Cached<List<DiscoverPodcast>>?> cachedTrending({
    required List<String> languages,
    int? category,
  }) async {
    final entry = await _read(_trendingKey(languages, category));
    if (entry == null || age(entry.at) > discoverTrendingTtl) return null;
    final data = entry.data;
    // An empty list is absent: the old build stored empty answers as fresh.
    if (data is! List || data.isEmpty) return null;
    return Cached([
      for (final p in data) ?DiscoverPodcast.fromJson(p),
    ], entry.at);
  }

  /// Asks the directory and stores the answer. An empty answer is not stored
  /// as a fresh entry (so the next open asks again): the last non-empty copy,
  /// if there is one, is returned instead, with its own time.
  Future<Cached<List<DiscoverPodcast>>> fetchTrending({
    required List<String> languages,
    int? category,
  }) async {
    final podcasts = await _api.trending(
      languages: _sorted(languages),
      category: category,
    );
    final at = _now();
    if (podcasts.isEmpty) {
      final kept = await cachedTrending(
        languages: languages,
        category: category,
      );
      return kept != null && kept.value.isNotEmpty
          ? kept
          : Cached(podcasts, at);
    }
    await _write(_trendingKey(languages, category), at, [
      for (final p in podcasts) p.toJson(),
    ]);
    return Cached(podcasts, at);
  }

  /// The cached home suggestions for [language]; null when there is none or
  /// it is older than 24 h (like trending, but under its own key).
  Future<Cached<List<DiscoverPodcast>>?> cachedHomeSuggestions({
    String? language,
  }) async {
    final entry = await _read(_homeKey(language));
    if (entry == null || age(entry.at) > discoverTrendingTtl) return null;
    final data = entry.data;
    if (data is! List) return null;
    return Cached([
      for (final p in data) ?DiscoverPodcast.fromJson(p),
    ], entry.at);
  }

  /// Asks the directory for the home suggestions and stores the answer.
  Future<Cached<List<DiscoverPodcast>>> fetchHomeSuggestions({
    String? language,
  }) async {
    final podcasts = await _api.homeSuggestions(
      language: language?.trim().toLowerCase(),
    );
    final at = _now();
    await _write(_homeKey(language), at, [
      for (final p in podcasts) p.toJson(),
    ]);
    return Cached(podcasts, at);
  }

  /// The cached new shows for these languages; null when there is none or it
  /// is older than 24 h (like trending).
  Future<Cached<List<DiscoverPodcast>>?> cachedNewShows({
    required List<String> languages,
  }) async {
    final entry = await _read(_newShowsKey(languages));
    if (entry == null || age(entry.at) > discoverTrendingTtl) return null;
    final data = entry.data;
    if (data is! List) return null;
    return Cached([
      for (final p in data) ?DiscoverPodcast.fromJson(p),
    ], entry.at);
  }

  /// Asks the directory for the new shows and stores the answer.
  Future<Cached<List<DiscoverPodcast>>> fetchNewShows({
    required List<String> languages,
  }) async {
    final podcasts = await _api.newShows(languages: _sorted(languages));
    final at = _now();
    await _write(_newShowsKey(languages), at, [
      for (final p in podcasts) p.toJson(),
    ]);
    return Cached(podcasts, at);
  }

  /// Whether opening Discover asks trending (or the new shows, or Home's
  /// suggestions) again.
  bool trendingNeedsRefresh(Cached<Object?> cached) =>
      age(cached.fetchedAt) > discoverTrendingRefreshAfter;

  Future<Cached<List<DiscoverCategory>>?> cachedCategories() async {
    final entry = await _read(_categoriesKey);
    if (entry == null || age(entry.at) > discoverCategoriesTtl) return null;
    final data = entry.data;
    // An empty list is absent: builds 20/21 stored empty answers as fresh,
    // which kept the chips out for 7 days.
    if (data is! List || data.isEmpty) return null;
    return Cached([
      for (final c in data) ?DiscoverCategory.fromJson(c),
    ], entry.at);
  }

  Future<Cached<List<DiscoverCategory>>> fetchCategories() async {
    final categories = await _api.categories();
    final at = _now();
    // An empty answer is more likely a glitch than the truth: not stored, so
    // the next open asks again.
    if (categories.isNotEmpty) {
      await _write(_categoriesKey, at, [
        for (final c in categories) c.toJson(),
      ]);
    }
    return Cached(categories, at);
  }

  /// The podcast with this GUID: from the cache for 7 days, else asked. Null
  /// when the directory does not know it or cannot be reached (and nothing
  /// is cached, not even an expired copy). Unknown GUIDs are not cached.
  Future<DiscoverPodcast?> podcastByGuid(String guid) {
    final key = guid.trim();
    return _guidInFlight[key] ??= _resolve(key).whenComplete(() {
      _guidInFlight.remove(key);
    });
  }

  Future<DiscoverPodcast?> _resolve(String guid) async {
    final key = _guidKey(guid);
    final entry = await _read(key);
    final cached = entry == null ? null : DiscoverPodcast.fromJson(entry.data);
    if (entry != null && cached != null && age(entry.at) <= discoverGuidTtl) {
      return cached;
    }
    try {
      final found = await _api.byGuid(guid);
      if (found == null) return cached;
      await _write(key, _now(), found.toJson());
      return found;
    } on SearchException {
      return cached;
    }
  }

  /// The podcasts [name] is credited in; not cached here (the server keeps
  /// it for an hour). Throws [SearchException].
  Future<List<DiscoverPodcast>> podcastsOfPerson(String name) =>
      _api.byPerson(name);

  Future<({DateTime at, Object? data})?> _read(String key) async {
    final text = await _cache.read(key);
    if (text == null) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      final at = json['at'];
      final parsed = at is String ? DateTime.tryParse(at) : null;
      return parsed == null ? null : (at: parsed, data: json['data']);
    } on FormatException {
      return null;
    }
  }

  Future<void> _write(String key, DateTime at, Object? data) => _cache.write(
    key,
    jsonEncode({'at': at.toUtc().toIso8601String(), 'data': data}),
  );
}
