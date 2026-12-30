import 'dart:async';

import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/library/continue_listening_row.dart';
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// A repository whose full subscriptions stream never emits: what Home shows
/// has to come from [watchHomePodcasts] (T2b of odd/tasks/build-23.md).
class _FullStreamNeverEmits extends FakePodcastRepository {
  _FullStreamNeverEmits(super.initial);

  int fullListeners = 0;

  @override
  Stream<List<Podcast>> watchSubscriptions() => Stream.multi((controller) {
    fullListeners++;
  });
}

void main() {
  final now = DateTime.utc(2026, 3, 1, 12);

  final alpha = podcastOf(
    'Alpha',
    episodes: [
      episodeOf('fresh', publishedAt: now.subtract(const Duration(hours: 3))),
      episodeOf('half', duration: const Duration(minutes: 30)),
    ],
  );

  testWidgets('the new episodes block renders without the full subscriptions '
      'stream emitting', (tester) async {
    final repo = _FullStreamNeverEmits([alpha]);
    await pumpApp(
      tester,
      repo,
      tab: ShellTab.home,
      overrides: [homeClockProvider.overrideWithValue(() => now)],
    );
    expect(find.byKey(const ValueKey('home-new-episodes')), findsOneWidget);
    expect(find.text('fresh'), findsOneWidget);
  });

  testWidgets('the continue-listening row renders without the full '
      'subscriptions stream emitting', (tester) async {
    final repo = _FullStreamNeverEmits([alpha]);
    final states = FakeEpisodeStateRepository()
      ..seed(
        alpha.feedUrl,
        'half',
        const EpisodeState(position: Duration(minutes: 1)),
      );
    await pumpApp(
      tester,
      repo,
      episodeStates: states,
      tab: ShellTab.home,
      overrides: [homeClockProvider.overrideWithValue(() => now)],
    );
    expect(find.byType(ContinueListeningHero), findsOneWidget);
  });
}
