import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:blackholecast/ui/widgets/empty_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_transcripts.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_history_repository.dart';
import '../support/fake_listening_stats_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// Local noon of 2026-05-10: "today" for the screen under test.
final now = DateTime(2026, 5, 10, 12);

HistoryEntry entry(
  String podcast,
  String guid,
  DateTime listenedAt, {
  String? title,
}) => HistoryEntry(
  feedUrl: Uri.parse('https://${podcast.toLowerCase()}.example.com/feed'),
  guid: guid,
  listenedAt: listenedAt.toUtc(),
  episodeTitle: title ?? 'Episode $guid',
  podcastTitle: podcast,
  enclosureUrl: Uri.parse(
    'https://${podcast.toLowerCase()}.example.com/$guid.mp3',
  ),
);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Lets the Undo snackbar time out (4 s plus its exit animation).
Future<void> snackBarGone(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<({FakeHistoryRepository history, FakeEpisodePlayer player})> open(
  WidgetTester tester,
  List<HistoryEntry> entries, {
  Duration weekListened = Duration.zero,
  List<Override> overrides = const [],
  FakeEpisodeTranscripts? transcripts,
}) async {
  final history = FakeHistoryRepository(entries);
  final player = FakeEpisodePlayer();
  final stats = FakeListeningStatsRepository()
    ..statsFor = (_, _) => ListeningStats(
      total: StatsTotals(listened: weekListened),
      episodesFinished: weekListened == Duration.zero ? 0 : 1,
    );
  await pumpApp(
    tester,
    FakePodcastRepository(),
    player: player,
    history: history,
    stats: stats,
    overrides: overrides,
    transcripts: transcripts,
  );
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  navigator.push<void>(
    MaterialPageRoute(builder: (_) => HistoryScreen(clock: () => now)),
  );
  await settle(tester);
  return (history: history, player: player);
}

HistoryEntry fileEntry(String guid, DateTime listenedAt, {String album = ''}) =>
    HistoryEntry(
      feedUrl: localFilesFeedUrl,
      guid: guid,
      listenedAt: listenedAt.toUtc(),
      episodeTitle: 'Lecture $guid',
      podcastTitle: album,
      enclosureUrl: localFilesFeedUrl.replace(path: '/$guid'),
    );

double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

void main() {
  testWidgets('a play of a file of My files is listed next to episodes, '
      'named by its album or "My files", and a tap plays it', (tester) async {
    final o = await open(tester, [
      fileEntry('f1', DateTime(2026, 5, 10, 11), album: 'Course'),
      fileEntry('f2', DateTime(2026, 5, 10, 10)),
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);
    expect(find.text('Lecture f1'), findsOneWidget);
    expect(find.textContaining('Course ·'), findsOneWidget);
    expect(find.textContaining('${l10n.myFilesTitle} ·'), findsOneWidget);
    expect(find.text('Episode a1'), findsOneWidget);
    await tester.tap(find.text('Lecture f1'));
    await settle(tester);
    expect(o.player.playCalls.single.$1.feedUrl, localFilesFeedUrl);
    expect(o.player.playCalls.single.$2.guid, 'f1');
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });

  testWidgets('the You tab opens the history', (tester) async {
    await pumpApp(
      tester,
      FakePodcastRepository([podcastOf('Alpha')]),
      history: FakeHistoryRepository(),
    );
    await openTab(tester, ShellTab.home);
    expect(find.byKey(const ValueKey('home-activity-history')), findsOneWidget);
    expect(find.byIcon(Icons.history), findsOneWidget);
    await openHomeActivity(tester, 'history');
    expect(find.byKey(const ValueKey('history-title')), findsOneWidget);
    expect(find.text(l10n.historyEmpty), findsOneWidget);
    expect(find.text(l10n.historyEmptyHint), findsOneWidget);
  });

  testWidgets('entries are grouped by day, last listen first', (tester) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 9, 22)),
      entry('Alpha', 'a2', DateTime(2026, 5, 2, 8)),
      entry('Bravo', 'b2', DateTime(2026, 5, 10, 11)),
    ]);

    expect(find.text(l10n.historyToday), findsOneWidget);
    expect(find.text(l10n.historyYesterday), findsOneWidget);
    expect(find.text('May 2, 2026'), findsOneWidget);
    final order = [
      l10n.historyToday,
      'Episode b2',
      'Episode a1',
      l10n.historyYesterday,
      'Episode b1',
      'May 2, 2026',
      'Episode a2',
    ].map((t) => top(tester, find.text(t))).toList();
    expect(order, [...order]..sort());
    expect(find.textContaining('Bravo · 11:00'), findsOneWidget);
  });

  testWidgets('search matches episode and podcast titles', (tester) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9), title: 'Rust tips'),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8), title: 'Go news'),
    ]);

    await tester.enterText(find.byType(TextField), 'rust');
    await settle(tester);
    expect(find.text('Rust tips'), findsOneWidget);
    expect(find.text('Go news'), findsNothing);

    await tester.enterText(find.byType(TextField), 'bravo');
    await settle(tester);
    expect(find.text('Go news'), findsOneWidget);
    expect(find.text('Rust tips'), findsNothing);

    await tester.enterText(find.byType(TextField), 'RÚST');
    await settle(tester);
    expect(find.text('Rust tips'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nothing here');
    await settle(tester);
    expect(find.text(l10n.historyNoMatches), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text(l10n.historyNoMatches),
        matching: find.byType(NoMatchLine),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the podcast filter narrows the list', (tester) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8)),
    ]);

    await tester.tap(find.byTooltip(l10n.historyFilter));
    await settle(tester);
    await tester.tap(find.text('Bravo').last);
    await settle(tester);
    expect(find.text('Episode b1'), findsOneWidget);
    expect(find.text('Episode a1'), findsNothing);

    await tester.tap(find.byTooltip(l10n.historyFilter));
    await settle(tester);
    await tester.tap(find.text(l10n.historyAllPodcasts));
    await settle(tester);
    expect(find.text('Episode a1'), findsOneWidget);
  });

  testWidgets('Clear history is in its own menu, not in the filter', (
    tester,
  ) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8)),
    ]);

    await tester.tap(find.byTooltip(l10n.historyFilter));
    await settle(tester);
    expect(find.text(l10n.historyAllPodcasts), findsOneWidget);
    expect(find.text(l10n.historyClear), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);

    await tester.tap(find.byTooltip(l10n.historyOptions));
    await settle(tester);
    expect(find.text(l10n.historyClear), findsOneWidget);
    expect(find.text(l10n.historyAllPodcasts), findsNothing);
    expect(find.byIcon(Icons.filter_list), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
  });

  testWidgets('the podcast filter is remembered across opens', (tester) async {
    final store = InMemoryScreenPreferences();
    final entries = [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8)),
    ];
    final overrides = [
      screenPreferencesRepositoryProvider.overrideWithValue(store),
    ];
    await open(tester, entries, overrides: overrides);
    await tester.tap(find.byTooltip(l10n.historyFilter));
    await settle(tester);
    await tester.tap(find.text('Bravo').last);
    await settle(tester);
    expect(find.text('Episode a1'), findsNothing);

    // A fresh app on the same store starts filtered.
    await tester.pumpWidget(const SizedBox());
    await open(tester, entries, overrides: overrides);
    expect(find.text('Episode b1'), findsOneWidget);
    expect(find.text('Episode a1'), findsNothing);

    // Back to all podcasts is remembered too.
    await tester.tap(find.byTooltip(l10n.historyFilter));
    await settle(tester);
    await tester.tap(find.text(l10n.historyAllPodcasts));
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await open(tester, entries, overrides: overrides);
    expect(find.text('Episode a1'), findsOneWidget);
    expect(find.text('Episode b1'), findsOneWidget);
  });

  testWidgets('a swipe removes one entry, nothing else', (tester) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Alpha', 'a2', DateTime(2026, 5, 10, 8)),
    ]);

    await tester.drag(find.text('Episode a1'), const Offset(-600, 0));
    await settle(tester);

    expect(find.text('Episode a1'), findsNothing);
    expect(find.text('Episode a2'), findsOneWidget);
    // The removal is final once the Undo snackbar is gone.
    expect(find.text(l10n.historyUndo), findsOneWidget);
    await snackBarGone(tester);
    await settle(tester);
    expect(env.history.removed, [
      (Uri.parse('https://alpha.example.com/feed'), 'a1'),
    ]);
    expect(env.player.playCalls, isEmpty);
  });

  testWidgets('Undo after a swipe keeps the entry', (tester) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);

    await tester.drag(find.text('Episode a1'), const Offset(-600, 0));
    await settle(tester);
    expect(find.text('Episode a1'), findsNothing);
    await tester.tap(find.text(l10n.historyUndo));
    await settle(tester);
    await snackBarGone(tester);
    expect(find.text('Episode a1'), findsOneWidget);
    expect(env.history.removed, isEmpty);
  });

  testWidgets('leaving the screen finishes a pending removal', (tester) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);
    await tester.drag(find.text('Episode a1'), const Offset(-600, 0));
    await settle(tester);
    expect(env.history.removed, isEmpty);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
    expect(env.history.removed, hasLength(1));
  });

  testWidgets('a right-click on a row opens the same menu, at the pointer', (
    tester,
  ) async {
    await open(tester, [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))]);

    final at = tester.getTopLeft(find.byType(ListTile)) + const Offset(150, 20);
    await tester.tapAt(at, buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text(l10n.historyRemove), findsOneWidget);
    expect(
      tester
          .getTopLeft(find.byWidgetPredicate((w) => w is PopupMenuItem).first)
          .dx,
      closeTo(at.dx, 1),
    );
  });

  testWidgets('both menus hold Remove and the episode actions', (tester) async {
    await open(tester, [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))]);
    for (final secondary in [false, true]) {
      if (secondary) {
        await tester.tap(find.byType(ListTile), buttons: kSecondaryButton);
      } else {
        await tester.longPress(find.byType(ListTile));
      }
      await settle(tester);
      for (final label in [
        l10n.historyRemove,
        l10n.episodeDownload,
        l10n.episodeMenuMarkPlayed,
        l10n.episodeMenuPlayNext,
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$secondary $label');
      }
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
    }
  });

  testWidgets('a long press on a row opens the menu that removes it', (
    tester,
  ) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);

    await tester.longPress(find.text('Episode a1'));
    await settle(tester);
    await tester.tap(find.text(l10n.historyRemove));
    await settle(tester);
    await snackBarGone(tester);

    expect(env.history.removed, hasLength(1));
    expect(find.text(l10n.historyEmpty), findsOneWidget);
  });

  testWidgets('clear history asks first; cancel keeps everything', (
    tester,
  ) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8)),
    ]);

    await tester.tap(find.byTooltip(l10n.historyOptions));
    await settle(tester);
    await tester.tap(find.text(l10n.historyClear));
    await settle(tester);
    expect(find.text(l10n.historyClearTitle), findsOneWidget);
    expect(find.text(l10n.historyClearBody(2)), findsOneWidget);
    await tester.tap(find.text(l10n.dialogCancel));
    await settle(tester);
    expect(env.history.clearCalls, 0);
    expect(find.text('Episode a1'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.historyOptions));
    await settle(tester);
    await tester.tap(find.text(l10n.historyClear));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.historyClear));
    await settle(tester);
    expect(env.history.clearCalls, 1);
    expect(find.text(l10n.historyEmpty), findsOneWidget);
  });

  testWidgets('a tap opens the detail; its Play plays the snapshot', (
    tester,
  ) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);

    await tester.tap(find.text('Episode a1'));
    await settle(tester);
    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    expect(env.player.playCalls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('episode-detail-play')));
    await settle(tester);

    expect(env.player.playCalls, hasLength(1));
    final (podcast, episode) = env.player.playCalls.single;
    expect(podcast.title, 'Alpha');
    expect(episode.guid, 'a1');
    expect(
      episode.enclosure.url,
      Uri.parse('https://alpha.example.com/a1.mp3'),
    );
  });

  testWidgets('has no week summary card, even with time this week', (
    tester,
  ) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ], weekListened: const Duration(hours: 12, minutes: 40));

    expect(find.byKey(const ValueKey('history-summary')), findsNothing);
    expect(find.text(l10n.historyThisWeek('12 h 40 min')), findsNothing);
    expect(find.byKey(const ValueKey('history-title')), findsOneWidget);
  });

  testWidgets('a row shows thumbnail, stripped title, podcast and time', (
    tester,
  ) async {
    await open(tester, [
      HistoryEntry(
        feedUrl: Uri.parse('https://alpha.example.com/feed'),
        guid: 'a1',
        listenedAt: DateTime(2026, 5, 10, 9).toUtc(),
        episodeTitle: 'Alpha - 12 Caf&eacute; talk',
        podcastTitle: 'Alpha',
        enclosureUrl: Uri.parse('https://alpha.example.com/a1.mp3'),
        imageUrl: Uri.parse('https://alpha.example.com/a1.jpg'),
      ),
    ]);
    expect(find.text('12 Café talk'), findsOneWidget);
    expect(find.text('Alpha - 12 Caf&eacute; talk'), findsNothing);
    expect(find.textContaining('Alpha · 9:00'), findsOneWidget);
    final cover = tester.widget<CoverImage>(find.byType(CoverImage));
    expect(cover.url, Uri.parse('https://alpha.example.com/a1.jpg'));
    expect(cover.size, 56);
  });

  testWidgets('the search field is the filled field and has no outline', (
    tester,
  ) async {
    await open(tester, [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))]);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.filled, isTrue);
    expect(field.decoration?.prefixIcon, isNotNull);
  });

  testWidgets('the filter menu lists the podcasts', (tester) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8)),
    ]);
    await tester.tap(find.byTooltip(l10n.historyFilter));
    await settle(tester);
    expect(find.text(l10n.historyAllPodcasts), findsOneWidget);
    expect(find.text('Alpha'), findsWidgets);
    expect(find.text('Bravo'), findsWidgets);
  });

  testWidgets('with one podcast there is no filter, only the ⋯ menu', (
    tester,
  ) async {
    await open(tester, [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))]);
    expect(find.byTooltip(l10n.historyFilter), findsNothing);
    await tester.tap(find.byTooltip(l10n.historyOptions));
    await settle(tester);
    expect(find.text(l10n.historyAllPodcasts), findsNothing);
    expect(find.text(l10n.historyClear), findsOneWidget);
  });

  testWidgets('no amber on the history', (tester) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ], weekListened: const Duration(hours: 5));
    final amber = Theme.of(tester.element(find.byType(HistoryScreen)))
        .colorScheme
        .primary;
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      expect(t.style?.color, isNot(amber), reason: '${t.data}');
    }
    expect(
      BhcColors.of(tester.element(find.byType(HistoryScreen))).text,
      isNot(amber),
    );
  });

  testWidgets('Yesterday is the previous calendar day, also across a DST '
      'change (run with TZ=America/New_York to exercise it)', (tester) async {
    final day = DateTime(2026, 3, 9, 12);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      history: FakeHistoryRepository([
        entry('Alpha', 'a1', DateTime(2026, 3, 8, 10)),
      ]),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push<void>(
          MaterialPageRoute(builder: (_) => HistoryScreen(clock: () => day)),
        );
    await settle(tester);
    expect(find.text(l10n.historyYesterday), findsOneWidget);
  });

  group('Transcribe in the long-press menu', () {
    final onDevice = [
      platformServicesProvider.overrideWithValue(
        platformServicesFor(TargetPlatform.iOS),
      ),
    ];

    testWidgets('offered when the episode has no transcript', (tester) async {
      await open(tester, [
        entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      ], overrides: onDevice);
      await tester.longPress(find.text('Episode a1'));
      await settle(tester);
      expect(find.text(l10n.historyRemove), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsOneWidget);
    });

    testWidgets('hidden without on-device transcription', (tester) async {
      await open(
        tester,
        [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
        overrides: [
          platformServicesProvider.overrideWithValue(
            platformServicesFor(TargetPlatform.fuchsia),
          ),
        ],
      );
      await tester.longPress(find.text('Episode a1'));
      await settle(tester);
      expect(find.text(l10n.historyRemove), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
    });

    testWidgets('hidden when a transcript exists', (tester) async {
      await open(
        tester,
        [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
        overrides: onDevice,
        transcripts: FakeEpisodeTranscripts()
          ..generated['a1'] = [
            const TranscriptSegment(start: Duration.zero, text: 'Hi'),
          ],
      );
      await tester.longPress(find.text('Episode a1'));
      await settle(tester);
      expect(find.text(l10n.historyRemove), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
    });
  });
}
