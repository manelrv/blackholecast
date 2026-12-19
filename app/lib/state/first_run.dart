import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/app_database.dart';
import '../data/database/sync_keys.dart';
import '../domain/discover.dart';
import '../domain/discover_ranking.dart' show primaryLanguage;
import '../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../domain/first_run.dart';
import '../domain/search_repository.dart';
import 'discover.dart';
import 'providers.dart';

/// The "welcome seen" flag. In memory and already seen by default (tests, a
/// start-up without a database never show the welcome); bootstrap overrides
/// it with [SettingsWelcomeRepository].
final welcomeRepositoryProvider = Provider<WelcomeRepository>(
  (ref) => InMemoryWelcomeRepository(seen: true),
);

/// [WelcomeRepository] held in memory.
class InMemoryWelcomeRepository implements WelcomeRepository {
  InMemoryWelcomeRepository({this._seen = false});

  bool _seen;

  @override
  Future<bool> isSeen() async => _seen;

  @override
  Future<void> markSeen() async => _seen = true;
}

/// The flag in the device's settings table ([LocalSettings.welcomeSeen]).
class SettingsWelcomeRepository implements WelcomeRepository {
  SettingsWelcomeRepository(this._db);

  final AppDatabase _db;

  @override
  Future<bool> isSeen() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(LocalSettings.welcomeSeen))).getSingleOrNull();
    return row?.value == 'true';
  }

  @override
  Future<void> markSeen() => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: LocalSettings.welcomeSeen, value: 'true'),
      );
}

/// What Home's "Start here" block shows of the directory's trending list.
class HomeTrendingState {
  const HomeTrendingState({
    this.language,
    this.podcasts,
    this.loading = true,
    this.error,
    this.available = true,
  });

  /// The device language (primary subtag) the list is for; null asks for any.
  final String? language;

  /// The list; null while there is no copy (cached or fresh).
  final List<DiscoverPodcast>? podcasts;

  /// The directory is being asked.
  final bool loading;

  /// Why the last ask failed (a cached copy, if any, is still in [podcasts]).
  final SearchErrorKind? error;

  /// False in a build without a server: nothing remote is shown.
  final bool available;

  HomeTrendingState copyWith({
    List<DiscoverPodcast>? podcasts,
    bool? loading,
    SearchErrorKind? Function()? error,
    bool? available,
  }) => HomeTrendingState(
    language: language,
    podcasts: podcasts ?? this.podcasts,
    loading: loading ?? this.loading,
    error: error == null ? this.error : error(),
    available: available ?? this.available,
  );
}

/// Home suggestions in the device language for Home's empty state (curated
/// first, then trending): the same repository, TTL and refresh rule as the
/// Discover shelves of Search, under its own cache key (the cached copy first,
/// the directory when there is none or it is older than an hour; a failed ask
/// keeps the copy). Only alive while Home shows the block.
class HomeTrendingController extends Notifier<HomeTrendingState> {
  @override
  HomeTrendingState build() {
    final language = primaryLanguage(ref.read(deviceLanguageProvider));
    unawaited(Future.microtask(load));
    return HomeTrendingState(language: language);
  }

  /// Shows what is cached and asks the directory when needed; [force] (Retry)
  /// always asks.
  Future<void> load({bool force = false}) async {
    final repo = ref.read(discoverRepositoryProvider);
    final language = state.language;
    final cached = await repo.cachedHomeSuggestions(language: language);
    if (!ref.mounted) return;
    final stale = cached == null || force || repo.trendingNeedsRefresh(cached);
    state = state.copyWith(
      podcasts: cached?.value,
      loading: stale,
      error: () => null,
    );
    if (!stale) return;
    try {
      final fresh = await repo.fetchHomeSuggestions(language: language);
      if (!ref.mounted) return;
      state = state.copyWith(podcasts: fresh.value, loading: false);
    } on SearchException catch (e) {
      if (!ref.mounted) return;
      final notConfigured = e.kind == SearchErrorKind.notConfigured;
      state = state.copyWith(
        loading: false,
        available: !notConfigured,
        error: () => notConfigured ? null : e.kind,
      );
    }
  }
}

final homeTrendingProvider =
    NotifierProvider.autoDispose<HomeTrendingController, HomeTrendingState>(
      HomeTrendingController.new,
    );

/// Whether Home's full start block is latched open for this app session:
/// once it has shown (no subscriptions), following a suggestion does not close
/// it, so the rest of the list stays in reach. It closes with "Done", when
/// the app comes back from the background (not after a mere `inactive`, such
/// as a system dialog) and at the next cold start. Memory only: never
/// persisted nor synced.
class HomeStartSession extends Notifier<bool> with WidgetsBindingObserver {
  bool _wentToBackground = false;

  /// Import OPML or Sign in was tapped: the subscriptions about to arrive
  /// are not from this list, so it must not latch again until some do or a
  /// suggestion is followed.
  bool _suppressed = false;

  @override
  bool build() {
    ref.listen(subscriptionsProvider, (_, next) {
      if (next.value?.isNotEmpty ?? false) _suppressed = false;
    });
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(this));
    return false;
  }

  /// The full block is showing: keep it open from now on. [force] is a
  /// follow from the list itself, which overrides [closeForNewLibrary].
  void keepOpen({bool force = false}) {
    if (force) _suppressed = false;
    if (_suppressed) return;
    if (!state) state = true;
  }

  /// Import OPML or Sign in: a whole library may arrive, so the list closes
  /// (with no subscriptions the full block still shows by the usual rule).
  void closeForNewLibrary() {
    _suppressed = true;
    close();
  }

  /// "Done" (or the app came back): the usual rules by subscriptions apply.
  void close() {
    if (state) state = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _wentToBackground = true;
      case AppLifecycleState.resumed:
        if (_wentToBackground) {
          _wentToBackground = false;
          close();
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }
}

final homeStartSessionProvider = NotifierProvider<HomeStartSession, bool>(
  HomeStartSession.new,
);

/// A follow from the start block that can still be undone.
class HomeStartFollow {
  HomeStartFollow._(this.podcast, this.slot);

  final DiscoverPodcast podcast;
  final int slot;

  /// What took the slot after the confirmation; null while confirming, or
  /// when the suggestions ran out.
  DiscoverPodcast? replacement;
  bool swapped = false;
  Timer? _timer;
}

/// What the start block shows right now: the podcasts in its slots (empty
/// until the first follow: then they are the first suggestions), the ones
/// followed from it this session and the slots fading in.
class HomeStartSlotsState {
  const HomeStartSlotsState({
    this.slots = const [],
    this.followed = const [],
    this.fading = const {},
  });

  final List<DiscoverPodcast> slots;
  final List<DiscoverPodcast> followed;
  final Set<Uri> fading;

  HomeStartSlotsState copyWith({
    List<DiscoverPodcast>? slots,
    List<DiscoverPodcast>? followed,
    Set<Uri>? fading,
  }) => HomeStartSlotsState(
    slots: slots ?? this.slots,
    followed: followed ?? this.followed,
    fading: fading ?? this.fading,
  );
}

/// Fixed slots of Home's start block (`design/home-start-follow/03-...`): a
/// followed row shows "Following" for [homeStartConfirm] and then its slot
/// takes the next suggestion not followed yet, so the list never grows nor
/// moves. Timers drive the state; animations are only the look. Reset when
/// the session latch closes.
class HomeStartSlots extends Notifier<HomeStartSlotsState> {
  final _timers = <Timer>{};
  HomeStartFollow? _last;

  @override
  HomeStartSlotsState build() {
    ref.listen(homeStartSessionProvider, (_, open) {
      if (!open) _reset();
    });
    ref.onDispose(_cancelAll);
    return const HomeStartSlotsState();
  }

  void _cancelAll() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  void _reset() {
    _cancelAll();
    _last = null;
    state = const HomeStartSlotsState();
  }

  bool _subscribed(Uri feedUrl) {
    final feed = normalizeFeedUrl(feedUrl);
    return (ref.read(subscriptionsProvider).value ?? const []).any(
      (p) => normalizeFeedUrl(p.feedUrl) == feed,
    );
  }

  /// The first [rows] suggestions not followed yet.
  List<DiscoverPodcast> initialSlots(
    List<DiscoverPodcast> trending,
    int rows,
  ) => [
    for (final p in trending)
      if (!_subscribed(p.feedUrl)) p,
  ].take(rows).toList();

  /// [podcast] was just followed from the slots [shown]: it keeps its place
  /// and gets replaced after [homeStartConfirm].
  HomeStartFollow followed(
    List<DiscoverPodcast> shown,
    DiscoverPodcast podcast,
  ) {
    final slots = state.slots.isEmpty ? shown : state.slots;
    final entry = HomeStartFollow._(
      podcast,
      slots.indexWhere((p) => p.feedUrl == podcast.feedUrl),
    );
    _last = entry;
    state = state.copyWith(
      slots: slots,
      followed: [
        for (final p in state.followed)
          if (p.feedUrl != podcast.feedUrl) p,
        podcast,
      ],
    );
    entry._timer = _later(homeStartConfirm, () => _swap(entry));
    return entry;
  }

  Timer _later(Duration d, void Function() f) {
    late final Timer t;
    t = Timer(d, () {
      _timers.remove(t);
      f();
    });
    _timers.add(t);
    return t;
  }

  void _swap(HomeStartFollow entry) {
    entry.swapped = true;
    final slots = [...state.slots];
    final i = slots.indexWhere((p) => p.feedUrl == entry.podcast.feedUrl);
    if (i < 0) return;
    final trending = ref.read(homeTrendingProvider).podcasts ?? const [];
    final next = trending
        .where(
          (p) =>
              !_subscribed(p.feedUrl) &&
              !slots.any((s) => s.feedUrl == p.feedUrl),
        )
        .firstOrNull;
    if (next == null) return;
    slots[i] = next;
    entry.replacement = next;
    state = state.copyWith(
      slots: slots,
      fading: {...state.fading, next.feedUrl},
    );
    _later(homeStartFade, () {
      state = state.copyWith(fading: {...state.fading}..remove(next.feedUrl));
    });
  }

  /// "Undo" of the last follow: unfollows (no confirmation: it takes back what
  /// was just done) and puts the podcast back in its slot.
  Future<void> undo(HomeStartFollow entry) async {
    if (!identical(entry, _last)) return;
    _last = null;
    entry._timer?.cancel();
    final slots = [...state.slots];
    final replacement = entry.replacement;
    if (replacement != null) {
      final i = slots.indexWhere((p) => p.feedUrl == replacement.feedUrl);
      if (i >= 0) slots[i] = entry.podcast;
    }
    state = state.copyWith(
      slots: slots,
      followed: [
        for (final p in state.followed)
          if (p.feedUrl != entry.podcast.feedUrl) p,
      ],
      fading: {...state.fading}..remove(replacement?.feedUrl),
    );
    await ref
        .read(podcastRepositoryProvider)
        .unsubscribe(entry.podcast.feedUrl);
  }
}

final homeStartSlotsProvider =
    NotifierProvider<HomeStartSlots, HomeStartSlotsState>(HomeStartSlots.new);
