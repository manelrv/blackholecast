import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_history_repository.dart';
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

Future<({FakeHistoryRepository history, FakeEpisodePlayer player})> open(
  WidgetTester tester,
  List<HistoryEntry> entries,
) async {
  final history = FakeHistoryRepository(entries);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    player: player,
    overrides: [historyRepositoryProvider.overrideWithValue(history)],
  );
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  navigator.push<void>(
    MaterialPageRoute(builder: (_) => HistoryScreen(clock: () => now)),
  );
  await settle(tester);
  return (history: history, player: player);
}

double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

void main() {
  testWidgets('the You tab opens the history', (tester) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      overrides: [
        historyRepositoryProvider.overrideWithValue(FakeHistoryRepository()),
      ],
    );
    await openTab(tester, ShellTab.you);
    expect(find.widgetWithText(ListTile, l10n.historyTitle), findsOneWidget);
    expect(find.byIcon(Icons.history), findsOneWidget);
    await openYouEntry(tester, l10n.historyTitle);
    expect(find.widgetWithText(AppBar, l10n.historyTitle), findsOneWidget);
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

    await tester.enterText(find.byType(TextField), 'nothing here');
    await settle(tester);
    expect(find.text(l10n.historyNoMatches), findsOneWidget);
  });

  testWidgets('the podcast filter narrows the list', (tester) async {
    await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
      entry('Bravo', 'b1', DateTime(2026, 5, 10, 8)),
    ]);

    await tester.tap(find.byTooltip(l10n.historyFilterPodcast));
    await settle(tester);
    await tester.tap(find.text('Bravo').last);
    await settle(tester);
    expect(find.text('Episode b1'), findsOneWidget);
    expect(find.text('Episode a1'), findsNothing);

    await tester.tap(find.byTooltip(l10n.historyFilterPodcast));
    await settle(tester);
    await tester.tap(find.text(l10n.historyAllPodcasts));
    await settle(tester);
    expect(find.text('Episode a1'), findsOneWidget);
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
    expect(env.history.removed, [
      (Uri.parse('https://alpha.example.com/feed'), 'a1'),
    ]);
    expect(env.player.playCalls, isEmpty);
  });

  testWidgets('the row menu removes one entry', (tester) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);

    await tester.tap(find.byTooltip(l10n.episodeOptions));
    await settle(tester);
    await tester.tap(find.text(l10n.historyRemove));
    await settle(tester);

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

    await tester.tap(find.byTooltip(l10n.historyClear));
    await settle(tester);
    expect(find.text(l10n.historyClearTitle), findsOneWidget);
    expect(find.text(l10n.historyClearBody(2)), findsOneWidget);
    await tester.tap(find.text(l10n.dialogCancel));
    await settle(tester);
    expect(env.history.clearCalls, 0);
    expect(find.text('Episode a1'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.historyClear));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.historyClear));
    await settle(tester);
    expect(env.history.clearCalls, 1);
    expect(find.text(l10n.historyEmpty), findsOneWidget);
  });

  testWidgets('a tap plays the episode from its snapshot', (tester) async {
    final env = await open(tester, [
      entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
    ]);

    await tester.tap(find.text('Episode a1'));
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

  testWidgets('Yesterday is the previous calendar day, also across a DST '
      'change (run with TZ=America/New_York to exercise it)', (tester) async {
    final day = DateTime(2026, 3, 9, 12);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      overrides: [
        historyRepositoryProvider.overrideWithValue(
          FakeHistoryRepository([
            entry('Alpha', 'a1', DateTime(2026, 3, 8, 10)),
          ]),
        ),
      ],
    );
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push<void>(
          MaterialPageRoute(builder: (_) => HistoryScreen(clock: () => day)),
        );
    await settle(tester);
    expect(find.text(l10n.historyYesterday), findsOneWidget);
  });
}
