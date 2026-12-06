import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/app_database.dart';
import '../data/database/sync_keys.dart';
import '../domain/discover.dart';
import '../domain/discover_ranking.dart' show primaryLanguage;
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
