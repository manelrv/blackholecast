import 'dart:async';

import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/podcast/podcast_header.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

class _Repository extends FakePodcastRepository {
  _Repository(this.trimmed) : super([trimmed]);
  final Podcast trimmed;
  final full = Completer<List<Podcast>>();

  @override
  Stream<List<Podcast>> watchHomePodcasts() => Stream.value([trimmed]);

  @override
  Stream<List<Podcast>> watchSubscriptions() async* {
    yield await full.future;
  }
}

void main() {
  for (final removed in [false, true]) {
    testWidgets('mini resume → player → podcast, removed: $removed', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 30, 12);
      final recent = episodeOf(
        'Current',
        publishedAt: now,
        duration: const Duration(minutes: 30),
      );
      final older = episodeOf(
        'Older',
        publishedAt: now.subtract(const Duration(days: 30)),
      );
      final full = podcastOf('Alpha', episodes: [recent, older]);
      final trimmed = podcastOf('Alpha', episodes: [recent]);
      final repo = _Repository(trimmed);
      addTearDown(() {
        if (!repo.full.isCompleted) repo.full.complete([]);
      });
      final player = FakeEpisodePlayer();
      final states = FakeEpisodeStateRepository()
        ..seed(
          full.feedUrl,
          recent.guid,
          const EpisodeState(position: Duration(minutes: 3)),
        );
      await pumpApp(
        tester,
        repo,
        tab: ShellTab.home,
        player: player,
        episodeStates: states,
        overrides: [homeClockProvider.overrideWithValue(() => now)],
      );
      final mini = find.byType(MiniPlayer);
      await tester.tap(
        find.descendant(of: mini, matching: find.byTooltip('Play')),
      );
      await tester.pumpAndSettle();
      expect(player.state.podcast?.partial, isTrue);
      expect(player.state.episode?.guid, recent.guid);
      await tester.tap(mini);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-podcast')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final loading = find.byKey(const ValueKey('podcast-loading'));
      expect(loading, findsOneWidget);
      expect(find.byType(PodcastHeader), findsNothing);
      repo.full.complete(removed ? [] : [full]);
      await tester.pumpAndSettle();
      expect(loading, findsNothing);
      final screen = find.byType(PodcastScreen);
      if (removed) {
        expect(
          find.text(AppLocalizations.of(tester.element(screen)).podcastRemoved),
          findsOneWidget,
        );
        expect(find.byType(PodcastHeader), findsNothing);
      } else {
        expect(
          tester.widget<PodcastHeader>(find.byType(PodcastHeader)).episodes,
          2,
        );
        expect(find.text('Older'), findsOneWidget);
      }
    });
  }
}
