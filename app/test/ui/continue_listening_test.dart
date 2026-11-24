import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/library/continue_listening_row.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _thirty = Duration(minutes: 30);

void main() {
  final alpha = podcastOf(
    'Alpha',
    episodes: [
      episodeOf('one', duration: _thirty),
      episodeOf('two', duration: _thirty),
      episodeOf('three', duration: _thirty),
      episodeOf('nolen'),
    ],
  );
  final beta = podcastOf(
    'Beta',
    episodes: [episodeOf('uno', duration: _thirty)],
  );

  Finder cards() => find.byType(ContinueListeningCard, skipOffstage: false);

  Finder card(String guid) => find.byWidgetPredicate(
    (w) => w is ContinueListeningCard && w.episode.guid == guid,
    skipOffstage: false,
  );

  List<String> order(WidgetTester tester) => [
    for (final c in tester.widgetList<ContinueListeningCard>(cards()))
      c.episode.guid,
  ];

  Future<FakeEpisodeStateRepository> open(
    WidgetTester tester, {
    List<Podcast>? podcasts,
    void Function(Podcast, Episode)? onTap,
    void Function(FakeEpisodeStateRepository)? seed,
  }) async {
    final states = FakeEpisodeStateRepository();
    seed?.call(states);
    await pumpApp(
      tester,
      FakePodcastRepository(podcasts ?? [alpha, beta]),
      episodeStates: states,
      onEpisodeTap: onTap,
    );
    return states;
  }

  const started = EpisodeState(position: Duration(minutes: 1));

  testWidgets('hidden when nothing was started', (tester) async {
    await open(tester);
    expect(find.text(l10n.continueListeningTitle), findsNothing);
    expect(cards(), findsNothing);
  });

  testWidgets('a card shows title, podcast, progress and time left', (
    tester,
  ) async {
    await open(
      tester,
      seed: (s) => s.seed(
        alpha.feedUrl,
        'one',
        const EpisodeState(position: Duration(minutes: 10)),
      ),
    );
    expect(find.text(l10n.continueListeningTitle), findsOneWidget);
    final c = card('one');
    expect(c, findsOneWidget);
    expect(find.descendant(of: c, matching: find.text('one')), findsOneWidget);
    expect(
      find.descendant(of: c, matching: find.text('Alpha')),
      findsOneWidget,
    );
    final ring = tester.widget<OrbitRing>(
      find.descendant(of: c, matching: find.byType(OrbitRing)),
    );
    expect(ring.value, closeTo(10 / 30, 0.001));
    expect(
      find.descendant(of: c, matching: find.text(l10n.episodeRemaining(20))),
      findsOneWidget,
    );
  });

  testWidgets('an episode of unknown length shows what was listened', (
    tester,
  ) async {
    await open(
      tester,
      seed: (s) => s.seed(
        alpha.feedUrl,
        'nolen',
        const EpisodeState(position: Duration(minutes: 4, seconds: 5)),
      ),
    );
    expect(
      find.descendant(
        of: card('nolen'),
        matching: find.text(l10n.episodeListened('4:05')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('most recently played first; played, archived, unstarted and '
      'unlisted episodes are left out', (tester) async {
    await open(
      tester,
      seed: (s) {
        s.seed(
          alpha.feedUrl,
          'one',
          const EpisodeState(position: Duration(minutes: 5)),
        );
        s.seed(
          beta.feedUrl,
          'uno',
          const EpisodeState(position: Duration(minutes: 10)),
        );
        s.seed(alpha.feedUrl, 'two', const EpisodeState(played: true));
        s.seed(
          alpha.feedUrl,
          'three',
          const EpisodeState(position: Duration(minutes: 15), archived: true),
        );
        s.seed(
          Uri.parse('https://other.example.com/feed'),
          'x',
          const EpisodeState(position: Duration(minutes: 15)),
        );
      },
    );
    expect(order(tester), ['uno', 'one']);
  });

  testWidgets('at most ten cards', (tester) async {
    tester.view.physicalSize = const Size(4000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final many = podcastOf(
      'Many',
      episodes: [
        for (var i = 0; i < 12; i++) episodeOf('e$i', duration: _thirty),
      ],
    );
    await open(
      tester,
      podcasts: [many],
      seed: (s) {
        for (var i = 0; i < 12; i++) {
          s.seed(many.feedUrl, 'e$i', started);
        }
      },
    );
    expect(cards(), findsNWidgets(10));
  });

  testWidgets('tapping a card plays the episode', (tester) async {
    final taps = <(Podcast, Episode)>[];
    await open(
      tester,
      onTap: (p, e) => taps.add((p, e)),
      seed: (s) => s.seed(alpha.feedUrl, 'one', started),
    );
    await tester.tap(card('one'));
    await tester.pumpAndSettle();
    expect(taps, hasLength(1));
    expect(taps.single.$1.title, 'Alpha');
    expect(taps.single.$2.guid, 'one');
  });

  testWidgets('the row updates live and hides again when emptied', (
    tester,
  ) async {
    final states = await open(tester);
    expect(find.text(l10n.continueListeningTitle), findsNothing);
    states.seed(alpha.feedUrl, 'one', started);
    await tester.pumpAndSettle();
    expect(card('one'), findsOneWidget);
    await states.markPlayed(alpha.feedUrl, 'one');
    await tester.pumpAndSettle();
    expect(find.text(l10n.continueListeningTitle), findsNothing);
  });

  group('card menu', () {
    Future<FakeEpisodeStateRepository> twoStarted(WidgetTester tester) => open(
      tester,
      seed: (s) {
        s.seed(alpha.feedUrl, 'one', started);
        s.seed(
          alpha.feedUrl,
          'two',
          const EpisodeState(position: Duration(minutes: 2)),
        );
      },
    );

    testWidgets('long press offers Mark played and Archive; Mark played '
        'removes the card', (tester) async {
      final states = await twoStarted(tester);
      await tester.longPress(card('one'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
      await tester.tap(find.text(l10n.episodeMenuMarkPlayed));
      await tester.pumpAndSettle();
      expect(states.markPlayedCalls, [(alpha.feedUrl, 'one')]);
      expect(card('one'), findsNothing);
      expect(card('two'), findsOneWidget);
    });

    testWidgets('the menu button archives, keeping the position, and '
        'removes the card', (tester) async {
      final states = await twoStarted(tester);
      await tester.tap(
        find.descendant(
          of: card('two'),
          matching: find.byTooltip(l10n.continueListeningOptions),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuArchive));
      await tester.pumpAndSettle();
      expect(states.archiveCalls, [(alpha.feedUrl, 'two')]);
      expect(card('two'), findsNothing);
      expect(card('one'), findsOneWidget);
      expect(
        (await states.get(alpha.feedUrl, 'two')).position,
        const Duration(minutes: 2),
      );
    });
  });
}
