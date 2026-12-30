// ignore_for_file: annotate_overrides
import 'dart:async';

import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_header.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

class _DelayedFull extends FakePodcastRepository {
  _DelayedFull(this.full, this.trimmed) : super([full]);

  final Podcast full;
  final Podcast trimmed;
  final ready = Completer<void>();

  @override
  Stream<List<Podcast>> watchSubscriptions() async* {
    await ready.future;
    yield [full];
  }

  // On the pre-Home-stream baseline this is just an unused extra method.
  Stream<List<Podcast>> watchHomePodcasts() => Stream.value([trimmed]);
}

void main() {
  testWidgets(
    'a Home-opened podcast never bulk-unplays just its recent items',
    (tester) async {
      final now = DateTime.utc(2026, 3, 1, 12);
      final fresh = episodeOf('fresh', publishedAt: now);
      final recent = episodeOf('recent', publishedAt: now);
      final old = episodeOf(
        'old',
        publishedAt: now.subtract(const Duration(days: 30)),
      );
      final full = podcastOf('Alpha', episodes: [fresh, recent, old]);
      final trimmed = podcastOf('Alpha', episodes: [fresh, recent]);
      final repo = _DelayedFull(full, trimmed);
      addTearDown(() {
        if (!repo.ready.isCompleted) repo.ready.complete();
      });
      final states = FakeEpisodeStateRepository()
        ..seed(full.feedUrl, 'recent', const EpisodeState(played: true))
        ..seed(full.feedUrl, 'old', const EpisodeState(played: true));
      await pumpApp(
        tester,
        repo,
        tab: ShellTab.home,
        episodeStates: states,
        overrides: [homeClockProvider.overrideWithValue(() => now)],
      );
      final freshRow = find.text('fresh');
      if (freshRow.evaluate().isEmpty) {
        repo.ready.complete();
        await tester.pumpAndSettle();
      }
      await tester.tap(freshRow);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('episode-detail-podcast')));
      // The full list has not loaded: only a loading state, no partial UI and
      // no action (the spinner never settles, so pump by hand).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('podcast-loading')), findsOneWidget);
      expect(find.byType(PodcastHeader), findsNothing);
      expect(
        find.byTooltip(
          AppLocalizations.of(tester.element(find.byType(PodcastScreen)))
              .moreOptions,
        ),
        findsNothing,
      );
      repo.ready.complete();
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(PodcastScreen)),
      );
      final header = tester.widget<PodcastHeader>(find.byType(PodcastHeader));
      final menu = find.byTooltip(l10n.moreOptions);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final unplay = find.text(l10n.podcastMarkAllUnplayed);
      expect(unplay, findsOneWidget);
      await tester.tap(unplay);
      await tester.pumpAndSettle();
      expect(
        {
          'count': header.episodes,
          'unplayed': states.markUnplayedCalls.map((c) => c.$2).toSet(),
        },
        {
          'count': 3,
          'unplayed': {'recent', 'old'},
        },
      );
    },
  );
}
