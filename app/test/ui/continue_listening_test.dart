import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:blackholecast/ui/library/continue_listening_row.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_transcripts.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/local_file_samples.dart';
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

  // The hero (most recent) and the smaller cards are both "cards": at most
  // ten in all, the hero first.
  bool isCard(Widget w) =>
      w is ContinueListeningHero || w is ContinueListeningCard;

  Finder cards() => find.byWidgetPredicate(isCard, skipOffstage: false);

  Finder card(String guid) => find.byWidgetPredicate(
    (w) =>
        (w is ContinueListeningHero && w.episode.guid == guid) ||
        (w is ContinueListeningCard && w.episode.guid == guid),
    skipOffstage: false,
  );

  List<String> order(WidgetTester tester) => [
    for (final w in tester.widgetList(cards()))
      if (w is ContinueListeningHero)
        w.episode.guid
      else
        (w as ContinueListeningCard).episode.guid,
  ];

  Future<FakeEpisodeStateRepository> open(
    WidgetTester tester, {
    List<Podcast>? podcasts,
    void Function(Podcast, Episode)? onTap,
    void Function(FakeEpisodeStateRepository)? seed,
    FakeEpisodeTranscripts? transcripts,
    bool onDevice = false,
    List<LocalFile> files = const [],
  }) async {
    final states = FakeEpisodeStateRepository();
    seed?.call(states);
    await pumpApp(
      tester,
      FakePodcastRepository(podcasts ?? [alpha, beta]),
      episodeStates: states,
      onEpisodeTap: onTap,
      localFiles: FakeLocalFileLibrary(files),
      transcripts: transcripts,
      overrides: [
        platformServicesProvider.overrideWithValue(
          platformServicesFor(
            onDevice ? TargetPlatform.iOS : TargetPlatform.fuchsia,
          ),
        ),
      ],
      tab: ShellTab.home,
    );
    return states;
  }

  const started = EpisodeState(position: Duration(minutes: 1));

  testWidgets('the row is on Home, no longer on Library', (tester) async {
    await open(tester, seed: (s) => s.seed(alpha.feedUrl, 'one', started));
    expect(find.text(l10n.continueListeningTitle), findsOneWidget);
    await openTab(tester, ShellTab.library);
    expect(find.text(l10n.continueListeningTitle), findsNothing);
  });

  testWidgets('a file of My files in progress is on the row with its title '
      'and a tap resumes it', (tester) async {
    final file = localFileOf(
      'f1',
      title: 'Lecture',
      album: 'Course',
      duration: _thirty,
    );
    (Podcast, Episode)? tapped;
    await open(
      tester,
      files: [file],
      onTap: (p, e) => tapped = (p, e),
      seed: (s) {
        s.seed(
          alpha.feedUrl,
          'one',
          const EpisodeState(position: Duration(minutes: 1)),
        );
        s.seed(
          localFilesFeedUrl,
          'f1',
          const EpisodeState(position: Duration(minutes: 10)),
        );
        // A file that was deleted: nothing to show.
        s.seed(
          localFilesFeedUrl,
          'gone',
          const EpisodeState(position: Duration(minutes: 3)),
        );
      },
    );
    expect(order(tester), ['f1', 'one']);
    expect(
      find.descendant(of: card('f1'), matching: find.text('Lecture')),
      findsOneWidget,
    );
    await tester.tap(card('f1'));
    await tester.pump();
    expect(tapped!.$1.feedUrl, localFilesFeedUrl);
    expect(tapped!.$2.guid, 'f1');
  });

  testWidgets('hidden when nothing was started', (tester) async {
    await open(tester);
    expect(find.text(l10n.continueListeningTitle), findsNothing);
    expect(cards(), findsNothing);
  });

  testWidgets('the hero card shows title, podcast, progress and time left', (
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
    expect(c.evaluate().single.widget, isA<ContinueListeningHero>());
    final bar = tester.widget<LinearProgressIndicator>(
      find.descendant(of: c, matching: find.byType(LinearProgressIndicator)),
    );
    expect(bar.value, closeTo(10 / 30, 0.001));
    expect(
      find.descendant(of: c, matching: find.text(l10n.libraryTimeLeft(0, 20))),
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

  testWidgets('at most ten cards (the hero and nine smaller ones)', (
    tester,
  ) async {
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
    expect(find.byType(ContinueListeningHero), findsOneWidget);
    expect(find.byType(ContinueListeningCard), findsNWidgets(9));
  });

  group('See all card', () {
    final seeAll = find.byKey(const ValueKey('continue-see-all'));

    testWidgets('ends the carousel and opens the History screen', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(
        tester,
        seed: (s) {
          s.seed(alpha.feedUrl, 'one', started);
          s.seed(alpha.feedUrl, 'two', started);
        },
      );
      expect(seeAll, findsOneWidget);
      expect(
        find.descendant(
          of: seeAll,
          matching: find.text(l10n.continueListeningSeeAll),
        ),
        findsOneWidget,
      );
      // After the last episode card.
      expect(
        tester.getTopLeft(seeAll).dx,
        greaterThan(tester.getTopLeft(card('two')).dx),
      );
      expect(tester.getSize(seeAll).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(seeAll).width, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(
          find.descendant(
            of: seeAll,
            matching: find.bySemanticsLabel(l10n.continueListeningSeeAll),
          ),
        ),
        matchesSemantics(
          label: l10n.continueListeningSeeAll,
          isButton: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
        ),
      );
      await tester.tap(seeAll);
      await tester.pumpAndSettle();
      expect(find.byType(HistoryScreen), findsOneWidget);
      handle.dispose();
    });

    testWidgets('is not there when only the hero is shown', (tester) async {
      await open(tester, seed: (s) => s.seed(alpha.feedUrl, 'one', started));
      expect(find.byType(ContinueListeningHero), findsOneWidget);
      expect(seeAll, findsNothing);
    });

    testWidgets('is not there when nothing was started', (tester) async {
      await open(tester);
      expect(seeAll, findsNothing);
    });

    testWidgets('is one card past the ten on a wide window', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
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
      expect(seeAll, findsOneWidget);
    });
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
    // A card resumes: it does not open the detail screen.
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });

  testWidgets('the hero button follows playback: Pause, Resume, Play', (
    tester,
  ) async {
    final player = FakeEpisodePlayer();
    final states = FakeEpisodeStateRepository()
      ..seed(alpha.feedUrl, 'one', started);
    await pumpApp(
      tester,
      FakePodcastRepository([alpha, beta]),
      episodeStates: states,
      player: player,
      tab: ShellTab.home,
    );
    Finder hero(String label) => find.descendant(
      of: find.byKey(const ValueKey('continue-hero-play')),
      matching: find.text(label),
    );
    expect(hero(l10n.playerPlay), findsOneWidget);
    // Its episode is playing: the button pauses.
    await player.play(alpha, alpha.episodes.first);
    await tester.pump();
    expect(hero(l10n.playerPause), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('continue-hero-play')));
    await tester.pump();
    expect(player.state.playing, isFalse);
    // Loaded and paused: it resumes, without loading it again.
    expect(hero(l10n.episodeNotesResume), findsOneWidget);
    final loads = player.playCalls.length;
    await tester.tap(find.byKey(const ValueKey('continue-hero-play')));
    await tester.pump();
    expect(player.state.playing, isTrue);
    expect(player.playCalls.length, loads);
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

    testWidgets('long press offers Transcribe where on-device transcription '
        'exists and the episode has no transcript', (tester) async {
      await open(
        tester,
        onDevice: true,
        seed: (s) => s.seed(alpha.feedUrl, 'one', started),
      );
      await tester.longPress(card('one'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcribeEpisodeAction), findsOneWidget);
    });

    testWidgets('no Transcribe without on-device transcription or with a '
        'generated transcript', (tester) async {
      await open(tester, seed: (s) => s.seed(alpha.feedUrl, 'one', started));
      await tester.longPress(card('one'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
    });

    testWidgets('no Transcribe when a transcript exists', (tester) async {
      await open(
        tester,
        onDevice: true,
        transcripts: FakeEpisodeTranscripts()
          ..generated['one'] = [
            const TranscriptSegment(start: Duration.zero, text: 'Hi'),
          ],
        seed: (s) => s.seed(alpha.feedUrl, 'one', started),
      );
      await tester.longPress(card('one'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
    });

    testWidgets('long press and right-click hold the episode actions', (
      tester,
    ) async {
      await twoStarted(tester);
      for (final secondary in [false, true]) {
        if (secondary) {
          await tester.tap(card('one'), buttons: kSecondaryButton);
        } else {
          await tester.longPress(card('one'));
        }
        await tester.pumpAndSettle();
        for (final label in [
          l10n.episodeDownload,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuPlayNext,
          l10n.episodeMenuDetails,
        ]) {
          expect(find.text(label), findsOneWidget, reason: '$secondary $label');
        }
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a right-click offers Mark played and Archive too', (
      tester,
    ) async {
      await twoStarted(tester);
      await tester.tap(card('one'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuMarkPlayed), findsOneWidget);
      expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
    });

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

    testWidgets('the semantics actions archive, keeping the position, and '
        'remove the card (no menu button over the cover)', (tester) async {
      final handle = tester.ensureSemantics();
      final states = await twoStarted(tester);
      expect(find.byType(PopupMenuButton<Object>), findsNothing);
      final data = tester.getSemantics(card('two')).getSemanticsData();
      final actions = {
        for (final id in data.customSemanticsActionIds!)
          CustomSemanticsAction.getAction(id)!.label: id,
      };
      expect(actions.keys, {
        l10n.episodeMenuMarkPlayed,
        l10n.episodeMenuArchive,
      });
      // ignore: deprecated_member_use
      tester.binding.pipelineOwner.semanticsOwner!.performAction(
        tester.getSemantics(card('two')).id,
        SemanticsAction.customAction,
        actions[l10n.episodeMenuArchive],
      );
      await tester.pumpAndSettle();
      expect(states.archiveCalls, [(alpha.feedUrl, 'two')]);
      expect(card('two'), findsNothing);
      expect(card('one'), findsOneWidget);
      expect(
        (await states.get(alpha.feedUrl, 'two')).position,
        const Duration(minutes: 2),
      );
      handle.dispose();
    });
  });
}
