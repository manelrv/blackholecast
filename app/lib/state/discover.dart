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
import 'update_required.dart';

/// The directory behind our server (`BLACKHOLECAST_API_URL`); without one,
/// every call fails as not configured and Discover shows nothing remote.
final discoverApiProvider = Provider<DiscoverApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredDiscoverApi();
  }
  return ServerDiscoverApi(
    baseUrl: server,
    client: ref.watch(apiHttpClientProvider),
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
    this.newShows,
    this.forYou = const [],
    this.refreshing = false,
    this.inline = false,
    this.trendingCarried = false,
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

  /// For the chosen language (with "Todos", the [languages] of the library)
  /// and category; null while there is no copy.
  final Cached<List<DiscoverPodcast>>? trending;

  /// The newest podcasts of the directory in the chosen language (the
  /// [languages] when none is chosen); null while there is no copy.
  final Cached<List<DiscoverPodcast>>? newShows;
  final List<ForYouEntry> forYou;

  /// The directory is being asked.
  final bool refreshing;

  /// The ask in flight was started by choosing a language or category: the
  /// shelf reports it in place (no status line above it), so nothing moves.
  final bool inline;

  /// While [inline] is loading, [trending] still holds the rows of the
  /// previous selection (shown dimmed) because the new one has no copy yet.
  final bool trendingCarried;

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
    Cached<List<DiscoverPodcast>>? Function()? newShows,
    List<ForYouEntry>? forYou,
    bool? refreshing,
    bool? inline,
    bool? trendingCarried,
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
    newShows: newShows == null ? this.newShows : newShows(),
    forYou: forYou ?? this.forYou,
    refreshing: refreshing ?? this.refreshing,
    inline: inline ?? this.inline,
    trendingCarried: trendingCarried ?? this.trendingCarried,
    error: error == null ? this.error : error(),
  );
}

/// Most languages offered besides "Todos".
const discoverMaxLanguages = 3;

/// Most podroll items looked up by GUID in one go.
const _maxGuidLookups = 24;

/// Most followed podcasts whose podroll is read in one go.
const _maxPodrollFeeds = 40;

/// Loads Discover: the cache first, then the directory. Nothing here is on the
/// path of the local search.
class DiscoverController extends Notifier<DiscoverState> {
  var _selection = 0;
  var _newShowsSelection = 0;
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
    final categoriesReady = cachedCategories == null
        ? _fetchCategories(run)
        : Future<void>.value();
    await Future.wait([
      _loadTrending(subs, categoriesByFeed),
      _loadNewShows(),
      _loadForYou(subs, categoriesByFeed, run, after: categoriesReady),
    ]);
  }

  Future<void> selectLanguage(String? language) async {
    state = state.copyWith(language: () => language);
    await Future.wait([_reload(inline: true), _loadNewShows()]);
  }

  Future<void> selectCategory(int? category) async {
    state = state.copyWith(category: () => category);
    await _reload(inline: true);
  }

  /// Asks the directory again for the chosen selection (Retry).
  Future<void> retry() async {
    if (state.categories.isEmpty) unawaited(_fetchCategories(_run));
    await Future.wait([
      _reload(force: true),
      _loadNewShows(force: true),
      _loadForYou(
        ref.read(subscriptionsProvider).value ?? const <Podcast>[],
        ref.read(feedCategoriesProvider).value ?? const <Uri, List<String>>{},
        _run,
        force: true,
      ),
    ]);
  }

  /// The chips: only Trending depends on them.
  Future<void> _reload({bool force = false, bool inline = false}) {
    final subs = ref.read(subscriptionsProvider).value ?? const <Podcast>[];
    final byFeed =
        ref.read(feedCategoriesProvider).value ?? const <Uri, List<String>>{};
    return _loadTrending(subs, byFeed, force: force, inline: inline);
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
    bool inline = false,
  }) async {
    final selection = ++_selection;
    final language = state.language;
    final category = state.category;
    final languages = language == null ? state.languages : [language];
    final cached = await _repo.cachedTrending(
      languages: languages,
      category: category,
    );
    if (selection != _selection) return;
    final stale = cached == null || force || _repo.trendingNeedsRefresh(cached);
    // A selection change with no copy keeps the previous rows (dimmed) until
    // the answer arrives, so the shelf keeps its height.
    final carried = inline && stale && cached == null && state.trending != null;
    state = state.copyWith(
      trending: carried ? null : () => cached,
      refreshing: stale,
      inline: stale && inline,
      trendingCarried: carried,
      error: stale ? null : () => null,
    );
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
        inline: false,
        trendingCarried: false,
        error: () => null,
      );
    } on SearchException catch (e) {
      if (selection != _selection) return;
      final notConfigured = e.kind == SearchErrorKind.notConfigured;
      // Carried rows belong to the previous selection: a failure drops them
      // (only the error and Retry remain); a selection's own copy stays.
      final dropCarried = state.trendingCarried;
      state = state.copyWith(
        trending: dropCarried ? () => null : null,
        refreshing: false,
        inline: false,
        trendingCarried: false,
        available: !notConfigured,
        error: () => notConfigured ? null : e.kind,
      );
    }
  }

  /// The new shows in the chosen language, else the languages of the library
  /// (any language when there are none): the cached copy first, the directory when there
  /// is none or it is older than an hour. A failed ask keeps the copy; the
  /// trending shelf reports the failure.
  Future<void> _loadNewShows({bool force = false}) async {
    final selection = ++_newShowsSelection;
    final language = state.language;
    final languages = language == null ? state.languages : [language];
    final cached = await _repo.cachedNewShows(languages: languages);
    if (selection != _newShowsSelection) return;
    state = state.copyWith(newShows: () => cached);
    if (cached != null && !force && !_repo.trendingNeedsRefresh(cached)) {
      return;
    }
    try {
      final fresh = await _repo.fetchNewShows(languages: languages);
      if (selection == _newShowsSelection) {
        state = state.copyWith(newShows: () => fresh);
      }
    } on SearchException {
      // Whatever is cached stays.
    }
  }

  /// The language most subscriptions are in, else the device's.
  static String? _mainLanguage(List<Podcast> subs, String? device) {
    final counts = <String, int>{};
    for (final p in subs) {
      final l = primaryLanguage(p.language);
      if (l != null) counts[l] = (counts[l] ?? 0) + 1;
    }
    if (counts.isEmpty) return device;
    return counts.keys.reduce((a, b) {
      final c = counts[b]!.compareTo(counts[a]!);
      return c > 0 || (c == 0 && b.compareTo(a) < 0) ? b : a;
    });
  }

  /// "Para ti": the podroll of the followed podcasts and the trending of the
  /// top categories of the library, in its main language; whatever the chips
  /// say. The cached trending shows first, the directory refreshes it.
  Future<void> _loadForYou(
    List<Podcast> subs,
    Map<Uri, List<String>> categoriesByFeed,
    int run, {
    Future<void>? after,
    bool force = false,
  }) async {
    if (subs.isEmpty) {
      state = state.copyWith(forYou: const []);
      return;
    }
    await after;
    final podroll =
        await (_podroll ?? Future.value(const <PodrollCandidate>[]));
    if (run != _run) return;
    final language = _mainLanguage(
      subs,
      primaryLanguage(ref.read(deviceLanguageProvider)),
    );
    final languages = language == null ? const <String>[] : [language];
    final categories = topLibraryCategories(categoriesByFeed, state.categories);
    final byFeed = {
      for (final e in categoriesByFeed.entries)
        normalizeFeedUrl(e.key): e.value,
    };
    final pool = <int, List<DiscoverPodcast>>{};
    final stale = <DiscoverCategory>[];
    for (final c in categories) {
      final cached = await _repo.cachedTrending(
        languages: languages,
        category: c.id,
      );
      if (run != _run) return;
      if (cached != null) pool[c.id] = cached.value;
      if (cached == null || force || _repo.trendingNeedsRefresh(cached)) {
        stale.add(c);
      }
    }
    void rank() => state = state.copyWith(
      forYou: rankForYou(
        subscriptions: subs,
        categoriesByFeed: byFeed,
        trending: [for (final c in categories) ...?pool[c.id]],
        podroll: podroll,
      ),
    );
    rank();
    if (stale.isEmpty) return;
    await Future.wait([
      for (final c in stale)
        () async {
          try {
            final fresh = await _repo.fetchTrending(
              languages: languages,
              category: c.id,
            );
            pool[c.id] = fresh.value;
          } on SearchException {
            // Whatever is cached stays; the chips report the failure.
          }
        }(),
    ]);
    if (run == _run) rank();
  }

  /// What the followed creators recommend, as the directory describes it: an
  /// item with a GUID is looked up (the cache first) and shown with the
  /// directory's title, author and cover; one without a GUID only when its
  /// feed names it. Podcasts only, and never one that cannot be resolved to a
  /// titled podcast; at most [_maxGuidLookups] lookups.
  Future<List<PodrollCandidate>> _loadPodroll(List<Podcast> subs, int run) =>
      () async {
        final discovery = ref.read(discoveryRepositoryProvider);
        final out = <PodrollCandidate>[];
        final resolved = <String, DiscoverPodcast?>{};
        for (final sub in subs.take(_maxPodrollFeeds)) {
          final items = await discovery.watchPodroll(sub.feedUrl).first;
          for (final item in items) {
            if (run != _run) return out;
            final medium = item.medium?.toLowerCase();
            if (medium != null && medium != 'podcast') continue;
            final guid = item.feedGuid?.trim();
            final feed = item.feedUrl;
            final feedTitle = item.title?.trim();
            DiscoverPodcast? podcast;
            if (guid != null && guid.isNotEmpty) {
              if (!resolved.containsKey(guid) &&
                  resolved.length < _maxGuidLookups) {
                resolved[guid] = await _repo.podcastByGuid(guid);
              }
              podcast = resolved[guid];
            } else if (feed != null &&
                feedTitle != null &&
                feedTitle.isNotEmpty) {
              podcast = DiscoverPodcast(feedUrl: feed, title: feedTitle);
            }
            if (podcast == null || podcast.title.trim().isEmpty) continue;
            out.add(PodrollCandidate(from: sub, podcast: podcast));
          }
        }
        return out;
      }();
}

final discoverControllerProvider =
    NotifierProvider<DiscoverController, DiscoverState>(DiscoverController.new);

/// What the screen of one category shows: its trending in the language chosen
/// on Discover.
class DiscoverCategoryState {
  const DiscoverCategoryState({
    this.language,
    this.trending,
    this.refreshing = true,
    this.error,
  });

  /// The language the list is for; null is "All" (the library's languages).
  final String? language;

  /// The podcasts (trending, in the directory's order); null while there is
  /// no copy.
  final Cached<List<DiscoverPodcast>>? trending;

  /// The directory is being asked.
  final bool refreshing;

  /// Why the last ask failed (the copy, if any, is still in [trending]).
  final SearchErrorKind? error;
}

/// Loads the trending of one category (a Podcast Index id): the cached copy
/// first, the directory when there is none or it is older than an hour. The
/// language is Discover's own choice: choosing another one there or here
/// (through [DiscoverController.selectLanguage]) loads the list again.
class DiscoverCategoryController extends Notifier<DiscoverCategoryState> {
  DiscoverCategoryController(this.category);

  final int category;
  var _run = 0;

  DiscoverRepository get _repo => ref.read(discoverRepositoryProvider);

  @override
  DiscoverCategoryState build() {
    final language = ref.watch(
      discoverControllerProvider.select((s) => s.language),
    );
    final run = ++_run;
    unawaited(Future.microtask(() => _load(run, language)));
    return DiscoverCategoryState(language: language);
  }

  /// Asks the directory again (Retry).
  Future<void> retry() => _load(++_run, state.language, force: true);

  Future<void> _load(int run, String? language, {bool force = false}) async {
    final languages = language == null
        ? ref.read(discoverControllerProvider).languages
        : [language];
    final cached = await _repo.cachedTrending(
      languages: languages,
      category: category,
    );
    if (!ref.mounted || run != _run) return;
    final stale = cached == null || force || _repo.trendingNeedsRefresh(cached);
    state = DiscoverCategoryState(
      language: language,
      trending: cached,
      refreshing: stale,
    );
    if (!stale) return;
    try {
      final fresh = await _repo.fetchTrending(
        languages: languages,
        category: category,
      );
      if (!ref.mounted || run != _run) return;
      state = DiscoverCategoryState(
        language: language,
        trending: fresh,
        refreshing: false,
      );
    } on SearchException catch (e) {
      if (!ref.mounted || run != _run) return;
      state = DiscoverCategoryState(
        language: language,
        trending: cached,
        refreshing: false,
        error: e.kind,
      );
    }
  }
}

final discoverCategoryControllerProvider = NotifierProvider.autoDispose
    .family<DiscoverCategoryController, DiscoverCategoryState, int>(
      DiscoverCategoryController.new,
    );
