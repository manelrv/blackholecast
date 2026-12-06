import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/search_repository.dart';

/// In-memory [DiscoverCacheStore].
class MemoryDiscoverCache implements DiscoverCacheStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

/// A scripted [DiscoverApi]: answers from the maps and counts calls. Set
/// [failure] to make every call throw it.
class FakeDiscoverApi implements DiscoverApi {
  /// Trending by `languages|category` (languages joined by commas).
  final trendingBy = <String, List<DiscoverPodcast>>{};
  var categoryList = <DiscoverCategory>[];

  /// New shows by languages (joined by commas; empty is any).
  final newShowsBy = <String, List<DiscoverPodcast>>{};
  final guids = <String, DiscoverPodcast>{};

  /// Home suggestions by language (empty is any).
  final homeBy = <String, List<DiscoverPodcast>>{};
  final people = <String, List<DiscoverPodcast>>{};

  SearchException? failure;

  /// When set, trending waits for it (a slow directory).
  Future<void>? trendingGate;

  final trendingCalls = <String>[];
  final newShowsCalls = <String>[];
  final homeCalls = <String>[];
  var categoryCalls = 0;
  final guidCalls = <String>[];
  final personCalls = <String>[];

  static String trendingKey(List<String> languages, int? category) =>
      '${languages.join(',')}|${category ?? ''}';

  @override
  Future<List<DiscoverPodcast>> trending({
    required List<String> languages,
    int? category,
    int max = 30,
  }) async {
    final key = trendingKey(languages, category);
    trendingCalls.add(key);
    await trendingGate;
    if (failure != null) throw failure!;
    return trendingBy[key] ?? const [];
  }

  @override
  Future<List<DiscoverPodcast>> homeSuggestions({
    String? language,
    int max = 8,
  }) async {
    final key = language ?? '';
    homeCalls.add(key);
    await trendingGate;
    if (failure != null) throw failure!;
    return homeBy[key] ?? const [];
  }

  @override
  Future<List<DiscoverPodcast>> newShows({
    required List<String> languages,
    int max = 30,
  }) async {
    final key = languages.join(',');
    newShowsCalls.add(key);
    if (failure != null) throw failure!;
    return newShowsBy[key] ?? const [];
  }

  @override
  Future<List<DiscoverCategory>> categories() async {
    categoryCalls++;
    if (failure != null) throw failure!;
    return categoryList;
  }

  @override
  Future<DiscoverPodcast?> byGuid(String guid) async {
    guidCalls.add(guid);
    if (failure != null) throw failure!;
    return guids[guid];
  }

  @override
  Future<List<DiscoverPodcast>> byPerson(String name) async {
    personCalls.add(name);
    if (failure != null) throw failure!;
    return people[name] ?? const [];
  }
}

DiscoverPodcast discoverPodcastOf(
  String title, {
  String? author,
  String? language = 'es',
  List<DiscoverCategory> categories = const [],
  String? guid,
  num? score,
  Uri? image,
}) => DiscoverPodcast(
  feedUrl: Uri.parse('https://feeds.example.com/${title.toLowerCase()}.xml'),
  title: title,
  author: author,
  imageUrl: image,
  language: language,
  categories: categories,
  podcastGuid: guid,
  trendScore: score,
);

const history = DiscoverCategory(62, 'History');
const science = DiscoverCategory(77, 'Science');
const comedy = DiscoverCategory(12, 'Comedy');
