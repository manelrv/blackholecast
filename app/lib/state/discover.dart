import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/discover/server_discover_api.dart';
import '../data/discover/settings_discover_cache.dart';
import '../domain/discover.dart';
import '../domain/discover_ranking.dart';
import '../domain/discovery.dart';
import '../domain/podcast.dart';
import '../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../domain/search_repository.dart';
import 'providers.dart';

/// The directory behind our server (`BLACKHOLECAST_API_URL`); without one,
/// every call fails as not configured and Discover shows nothing remote.
final discoverApiProvider = Provider<DiscoverApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredDiscoverApi();
  }
  return ServerDiscoverApi(
    baseUrl: server,
    client: ref.watch(httpClientProvider),
    userAgent: userAgent,
    appToken: searchAppToken,
  );
});

/// The directory and its device cache (the `settings` table, no schema).
final discoverRepositoryProvider = Provider<DiscoverRepository>(
  (ref) => DiscoverRepository(
    api: ref.watch(discoverApiProvider),
    cache: SettingsDiscoverCache(ref.watch(databaseProvider)),
  ),
);

/// A podcast of the directory by its Podcasting 2.0 GUID (a GUID-only podroll
/// item); null when it is unknown or the directory cannot be reached.
final podcastByGuidProvider = FutureProvider.family<DiscoverPodcast?, String>(
  (ref, guid) => ref.watch(discoverRepositoryProvider).podcastByGuid(guid),
);

/// The podcasts a person is credited in, found by name. Fails like search.
final personPodcastsProvider =
    FutureProvider.family<List<DiscoverPodcast>, String>(
      (ref, name) =>
          ref.watch(discoverRepositoryProvider).podcastsOfPerson(name),
    );

/// The first clip of the newest episodes of the followed podcasts.
final recentSoundbitesProvider = StreamProvider<List<SoundbiteEntry>>(
  (ref) => ref.watch(discoveryRepositoryProvider).watchRecentSoundbites(),
);

/// The category names of the followed podcasts, by feed URL.
final feedCategoriesProvider = StreamProvider<Map<Uri, List<String>>>(
  (ref) => ref.watch(discoveryRepositoryProvider).watchFeedCategories(),
);

/// What the Discover shelves show.
class DiscoverState {
  const DiscoverState({
    this.opened = false,
    this.available = true,
    this.hasSubscriptions = false,
    this.languages = const [],
    this.language,
    this.categories = const [],
    this.category,
    this.trending,
    this.forYou = const [],
    this.refreshing = false,
    this.error,
  });

  /// [DiscoverController.open] has run.
  final bool opened;

  /// False when this build has no server: nothing remote is shown.
  final bool available;
  final bool hasSubscriptions;

  /// The languages to choose from, primary subtags (`es`); "Todos" is none.
  final List<String> languages;

  /// The chosen one; null is "Todos".
  final String? language;
  final List<DiscoverCategory> categories;

  /// The chosen category id; null is "Todas".
  final int? category;

  /// For the chosen language and category; null while there is no copy.
  final Cached<List<DiscoverPodcast>>? trending;
  final List<ForYouEntry> forYou;

  /// The directory is being asked.
  final bool refreshing;

  /// Why the last ask failed (the copy, if any, is still in [trending]).
  final SearchErrorKind? error;

  /// A copy; the nullable fields are given as functions so null can be set.
  DiscoverState copyWith({
    bool? opened,
    bool? available,
    bool? hasSubscriptions,
    List<String>? languages,
    String? Function()? language,
    List<DiscoverCategory>? categories,
    int? Function()? category,
    Cached<List<DiscoverPodcast>>? Function()? trending,
    List<ForYouEntry>? forYou,
    bool? refreshing,
    SearchErrorKind? Function()? error,
  }) => DiscoverState(
    opened: opened ?? this.opened,
    available: available ?? this.available,
    hasSubscriptions: hasSubscriptions ?? this.hasSubscriptions,
    languages: languages ?? this.languages,
    language: language == null ? this.language : language(),
    categories: categories ?? this.categories,
    category: category == null ? this.category : category(),
    trending: trending == null ? this.trending : trending(),
    forYou: forYou ?? this.forYou,
    refreshing: refreshing ?? this.refreshing,
    error: error == null ? this.error : error(),
  );
}

/// Most languages offered besides "Todos".
const discoverMaxLanguages = 3;

/// Most GUID-only podroll items looked up in one go.
const _maxGuidLookups = 12;

/// Most followed podcasts whose podroll is read in one go.
const _maxPodrollFeeds = 40;

/// Loads Discover: the cache first, then the directory. Nothing here is on the
/// path of the local search.
class DiscoverController extends Notifier<DiscoverState> {
  var _selection = 0;
  var _run = 0;
  Future<List<PodrollCandidate>>? _podroll;

  @override
  DiscoverState build() => const DiscoverState();

  DiscoverRepository get _repo => ref.read(discoverRepositoryProvider);

  /// Opens Discover: works out the languages, shows what is cached and asks
  /// the directory for what is missing or older than an hour.
  Future<void> open() async {
    final run = ++_run;
    // Listened to while their first value is awaited: a provider nobody
    // listens to is not started by a read.
    final listening = [
      ref.listen(subscriptionsProvider, (_, _) {}),
      ref.listen(feedCategoriesProvider, (_, _) {}),
    ];
    final List<Podcast> subs;
    final Map<Uri, List<String>> categoriesByFeed;
    try {
      subs = await ref.read(subscriptionsProvider.future);
      categoriesByFeed = await ref.read(feedCategoriesProvider.future);
    } finally {
      for (final l in listening) {
        l.close();
      }
    }
    if (run != _run) return;
    final device = primaryLanguage(ref.read(deviceLanguageProvider));
    final languages = _languages(subs, device);
    final keep = state.opened && languages.contains(state.language);
    state = state.copyWith(
      opened: true,
      hasSubscriptions: subs.isNotEmpty,
      languages: languages,
      language: () => keep
          ? state.language
          : subs.isEmpty && languages.contains(device)
          ? device
          : null,
    );
    final cachedCategories = await _repo.cachedCategories();
    if (run != _run) return;
    if (cachedCategories != null) {
      state = state.copyWith(categories: cachedCategories.value);
    }
    _podroll = _loadPodroll(subs, run);
    await Future.wait([
      _loadTrending(subs, categoriesByFeed),
      if (cachedCategories == null) _fetchCategories(run),
    ]);
  }

  Future<void> selectLanguage(String? language) async {
    state = state.copyWith(language: () => language);
    await _reload();
  }

  Future<void> selectCategory(int? category) async {
    state = state.copyWith(category: () => category);
    await _reload();
  }

  /// Asks the directory again for the chosen selection (Retry).
  Future<void> retry() async {
    if (state.categories.isEmpty) unawaited(_fetchCategories(_run));
    await _reload(force: true);
  }

  Future<void> _reload({bool force = false}) {
    final subs = ref.read(subscriptionsProvider).value ?? const <Podcast>[];
    final byFeed =
        ref.read(feedCategoriesProvider).value ?? const <Uri, List<String>>{};
    return _loadTrending(subs, byFeed, force: force);
  }

  /// Device language first, then the languages of the subscriptions, the most
  /// followed first; at most [discoverMaxLanguages].
  static List<String> _languages(List<Podcast> subs, String? device) {
    final counts = <String, int>{};
    for (final p in subs) {
      final l = primaryLanguage(p.language);
      if (l != null) counts[l] = (counts[l] ?? 0) + 1;
    }
    final byCount = counts.keys.toList()
      ..sort((a, b) {
        final c = counts[b]!.compareTo(counts[a]!);
        return c != 0 ? c : a.compareTo(b);
      });
    return [
      ?device,
      ...byCount.where((l) => l != device),
    ].take(discoverMaxLanguages).toList();
  }

  Future<void> _fetchCategories(int run) async {
    try {
      final fresh = await _repo.fetchCategories();
      if (run == _run) state = state.copyWith(categories: fresh.value);
    } on SearchException {
      // The chips stay out; trending reports the failure.
    }
  }

  Future<void> _loadTrending(
    List<Podcast> subs,
    Map<Uri, List<String>> categoriesByFeed, {
    bool force = false,
  }) async {
    final selection = ++_selection;
    final language = state.language;
    final category = state.category;
    final languages = language == null ? const <String>[] : [language];
    final cached = await _repo.cachedTrending(
      languages: languages,
      category: category,
    );
    if (selection != _selection) return;
    final stale = cached == null || force || _repo.trendingNeedsRefresh(cached);
    state = state.copyWith(
      trending: () => cached,
      refreshing: stale,
      error: stale ? null : () => null,
    );
    await _rank(subs, categoriesByFeed, selection);
    if (!stale) return;
    try {
      final fresh = await _repo.fetchTrending(
        languages: languages,
        category: category,
      );
      if (selection != _selection) return;
      state = state.copyWith(
        trending: () => fresh,
        refreshing: false,
        error: () => null,
      );
      await _rank(subs, categoriesByFeed, selection);
    } on SearchException catch (e) {
      if (selection != _selection) return;
      final notConfigured = e.kind == SearchErrorKind.notConfigured;
      state = state.copyWith(
        refreshing: false,
        available: !notConfigured,
        error: () => notConfigured ? null : e.kind,
      );
    }
  }

  Future<void> _rank(
    List<Podcast> subs,
    Map<Uri, List<String>> categoriesByFeed,
    int selection,
  ) async {
    if (subs.isEmpty) {
      state = state.copyWith(forYou: const []);
      return;
    }
    final List<PodrollCandidate> candidates =
        await (_podroll ?? Future.value(const <PodrollCandidate>[]));
    if (selection != _selection) return;
    state = state.copyWith(
      forYou: rankForYou(
        subscriptions: subs,
        categoriesByFeed: {
          for (final entry in categoriesByFeed.entries)
            normalizeFeedUrl(entry.key): entry.value,
        },
        trending: state.trending?.value ?? const [],
        podroll: candidates,
      ),
    );
  }

  /// What the followed creators recommend: a podroll item with a feed URL as
  /// it is, a GUID-only one resolved through the directory (the cache first).
  /// Podcasts only; at most [_maxGuidLookups] lookups.
  Future<List<PodrollCandidate>> _loadPodroll(List<Podcast> subs, int run) =>
      () async {
        final discovery = ref.read(discoveryRepositoryProvider);
        final out = <PodrollCandidate>[];
        var lookups = 0;
        for (final sub in subs.take(_maxPodrollFeeds)) {
          final items = await discovery.watchPodroll(sub.feedUrl).first;
          for (final item in items) {
            if (run != _run) return out;
            final medium = item.medium?.toLowerCase();
            if (medium != null && medium != 'podcast') continue;
            final feed = item.feedUrl;
            if (feed != null) {
              out.add(
                PodrollCandidate(
                  from: sub,
                  podcast: DiscoverPodcast(
                    feedUrl: feed,
                    title: item.title ?? feed.host,
                    podcastGuid: item.feedGuid,
                  ),
                ),
              );
            } else if (item.feedGuid != null && lookups < _maxGuidLookups) {
              lookups++;
              final found = await _repo.podcastByGuid(item.feedGuid!);
              if (found != null) {
                out.add(PodrollCandidate(from: sub, podcast: found));
              }
            }
          }
        }
        return out;
      }();
}

final discoverControllerProvider =
    NotifierProvider<DiscoverController, DiscoverState>(DiscoverController.new);
