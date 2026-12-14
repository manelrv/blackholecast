import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/library/library_screen.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_cover_cache_manager.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart' show episodeOf, podcastOf;

void main() {
  testWidgets('a library cell rebuilds only for the state of its newest '
      'episode', (tester) async {
    final now = DateTime.utc(2026, 11, 24, 12);
    final podcast = podcastOf(
      'Alpha',
      episodes: [
        episodeOf('old', publishedAt: now.subtract(const Duration(days: 5))),
        episodeOf('newest', publishedAt: now.subtract(const Duration(days: 1))),
      ],
    );
    final states = FakeEpisodeStateRepository();
    // The grid calls `now` once per cell build: a build counter through the
    // public parameter, no test-only hook in the widget.
    var builds = 0;
    DateTime clock() {
      builds++;
      return now;
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coverCacheManagerProvider.overrideWithValue(FakeCoverCacheManager()),
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          episodeStateRepositoryProvider.overrideWithValue(states),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: BhcTheme.dark(),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverPodcastGrid(podcasts: [podcast], now: clock),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dot = find.byKey(const ValueKey('new-episode-dot'));
    expect(dot, findsOneWidget);

    // Another episode of the podcast changes (a position save): no rebuild,
    // the dot stays.
    final before = builds;
    await states.savePosition(
      podcast.feedUrl,
      'old',
      const Duration(seconds: 9),
    );
    await tester.pumpAndSettle();
    expect(builds, before);
    expect(dot, findsOneWidget);

    // The newest episode is started: the dot goes.
    await states.savePosition(
      podcast.feedUrl,
      'newest',
      const Duration(seconds: 3),
    );
    await tester.pumpAndSettle();
    expect(builds, greaterThan(before));
    expect(dot, findsNothing);
  });

  testWidgets('no dot while the episode states are loading', (tester) async {
    final now = DateTime.utc(2026, 11, 24, 12);
    final podcast = podcastOf(
      'Alpha',
      episodes: [
        episodeOf('a', publishedAt: now.subtract(const Duration(days: 1))),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coverCacheManagerProvider.overrideWithValue(FakeCoverCacheManager()),
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          episodeStatesProvider.overrideWith(
            (ref, feed) => const Stream<Map<String, EpisodeState>>.empty(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: BhcTheme.dark(),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverPodcastGrid(podcasts: [podcast], now: () => now),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('new-episode-dot')), findsNothing);
  });

  testWidgets('scrolling does not rebuild the cells that stay on screen', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 24, 12);
    final podcasts = [
      for (var i = 0; i < 60; i++)
        podcastOf(
          'Podcast $i',
          episodes: [
            episodeOf('e', publishedAt: now.subtract(const Duration(days: 1))),
          ],
        ),
    ];
    // The grid calls `now` once per cell build (see the first test).
    var builds = 0;
    DateTime clock() {
      builds++;
      return now;
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coverCacheManagerProvider.overrideWithValue(FakeCoverCacheManager()),
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          episodeStateRepositoryProvider.overrideWithValue(
            FakeEpisodeStateRepository(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: BhcTheme.dark(),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [SliverPodcastGrid(podcasts: podcasts, now: clock)],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final onScreen = builds;
    expect(onScreen, greaterThan(6));

    // A few pixels: at most one new row (3 cells) comes in; the cells that
    // were already built keep their widgets.
    final before = builds;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -8));
    await tester.pump();
    expect(builds - before, lessThanOrEqualTo(3));
  });
}
