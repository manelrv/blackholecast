import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/stats/stats_screen.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_listening_stats_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final en = lookupAppLocalizations(const Locale('en'));

/// Local noon of Wednesday 2026-05-13: "today" for the screen under test.
final now = DateTime(2026, 5, 13, 12);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Duration min(int m) => Duration(minutes: m);

PodcastStats podcast(String title, int minutes, {Uri? image}) => PodcastStats(
  feedUrl: Uri.parse('https://${title.toLowerCase()}.example.com/feed'),
  title: title,
  imageUrl: image,
  listened: min(minutes),
);

/// Every bucket of [range], each listening `index + 1` minutes.
List<StatsBucketTotals> bucketsOf(StatsRange range, StatsBucket bucket) {
  final out = <StatsBucketTotals>[];
  var at = range.from!;
  var i = 0;
  while (at.isBefore(range.to!)) {
    out.add(StatsBucketTotals(start: at, listened: min(++i)));
    at = switch (bucket) {
      StatsBucket.day => DateTime(at.year, at.month, at.day + 1),
      StatsBucket.month => DateTime(at.year, at.month + 1),
      StatsBucket.year => DateTime(at.year + 1),
    };
  }
  return out;
}

ListeningStats full(StatsRange range, StatsBucket bucket) => ListeningStats(
  total: StatsTotals(
    listened: min(205),
    speedSaved: min(20),
    skipSaved: min(5),
  ),
  buckets: range.from == null
      ? [
          StatsBucketTotals(start: DateTime(2025), listened: min(100)),
          StatsBucketTotals(start: DateTime(2026), listened: min(105)),
        ]
      : bucketsOf(range, bucket),
  podcasts: [
    podcast('Alpha', 130),
    podcast('Bravo', 70),
    podcast('Charlie', 28),
  ],
  episodesFinished: 7,
);

Future<FakeListeningStatsRepository> open(
  WidgetTester tester, {
  String locale = 'en',
  ListeningStats Function(StatsRange, StatsBucket)? statsFor = full,
}) async {
  final repo = FakeListeningStatsRepository()..statsFor = statsFor;
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [listeningStatsRepositoryProvider.overrideWithValue(repo)],
  );
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  navigator.push<void>(
    MaterialPageRoute(builder: (_) => StatsScreen(clock: () => now)),
  );
  await settle(tester);
  return repo;
}

Finder bars() => find.byType(StatsBar);

IconButton arrow(WidgetTester tester, IconData icon) =>
    tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

DateTime? fromOf(FakeListeningStatsRepository r) => r.watched.last.$1.from;
DateTime? toOf(FakeListeningStatsRepository r) => r.watched.last.$1.to;

void main() {
  testWidgets('the library app bar opens the statistics', (tester) async {
    final repo = FakeListeningStatsRepository();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      overrides: [listeningStatsRepositoryProvider.overrideWithValue(repo)],
    );
    expect(find.widgetWithIcon(IconButton, Icons.bar_chart), findsOneWidget);
    await tester.tap(find.byTooltip(en.statsTitle));
    await settle(tester);
    expect(find.widgetWithText(AppBar, en.statsTitle), findsOneWidget);
    expect(find.text(en.statsEmpty), findsOneWidget);
  });

  testWidgets('opens on the current week, Sunday first in English', (
    tester,
  ) async {
    final repo = await open(tester);
    expect(fromOf(repo), DateTime(2026, 5, 10));
    expect(toOf(repo), DateTime(2026, 5, 17));
    expect(repo.watched.last.$2, StatsBucket.day);
    expect(find.text('May 10 – May 16, 2026'), findsOneWidget);
    expect(bars(), findsNWidgets(7));
    expect(find.text('Sun'), findsOneWidget);
    expect(find.text('Sat'), findsOneWidget);
  });

  testWidgets('the week starts on Monday in Spanish', (tester) async {
    final repo = await open(tester, locale: 'es');
    expect(fromOf(repo), DateTime(2026, 5, 11));
    expect(toOf(repo), DateTime(2026, 5, 18));
    expect(bars(), findsNWidgets(7));
  });

  testWidgets('month: calendar month with a bar per day', (tester) async {
    final repo = await open(tester);
    await tester.tap(find.text(en.statsMonth));
    await settle(tester);
    expect(fromOf(repo), DateTime(2026, 5));
    expect(toOf(repo), DateTime(2026, 6));
    expect(repo.watched.last.$2, StatsBucket.day);
    expect(find.text('May 2026'), findsOneWidget);
    expect(bars(), findsNWidgets(31));
  });

  testWidgets('year: calendar year with a bar per month', (tester) async {
    final repo = await open(tester);
    await tester.tap(find.text(en.statsYear));
    await settle(tester);
    expect(fromOf(repo), DateTime(2026));
    expect(toOf(repo), DateTime(2027));
    expect(repo.watched.last.$2, StatsBucket.month);
    expect(find.text('2026'), findsOneWidget);
    expect(bars(), findsNWidgets(12));
    expect(find.text('Jan'), findsOneWidget);
    expect(find.text('Dec'), findsOneWidget);
  });

  testWidgets('all time: no bounds, a bar per year, no arrows', (tester) async {
    final repo = await open(tester);
    await tester.tap(find.text(en.statsAllTime));
    await settle(tester);
    expect(fromOf(repo), isNull);
    expect(toOf(repo), isNull);
    expect(repo.watched.last.$2, StatsBucket.year);
    expect(bars(), findsNWidgets(2));
    expect(find.text('2025'), findsOneWidget);
    expect(find.byTooltip(en.statsPrevious), findsNothing);
    expect(find.byTooltip(en.statsNext), findsNothing);
  });

  testWidgets('the arrows move between periods, never into the future', (
    tester,
  ) async {
    final repo = await open(tester);
    expect(arrow(tester, Icons.chevron_right).onPressed, isNull);

    await tester.tap(find.byTooltip(en.statsPrevious));
    await settle(tester);
    expect(fromOf(repo), DateTime(2026, 5, 3));
    expect(toOf(repo), DateTime(2026, 5, 10));
    expect(find.text('May 3 – May 9, 2026'), findsOneWidget);
    expect(arrow(tester, Icons.chevron_right).onPressed, isNotNull);

    await tester.tap(find.byTooltip(en.statsNext));
    await settle(tester);
    expect(fromOf(repo), DateTime(2026, 5, 10));
    expect(arrow(tester, Icons.chevron_right).onPressed, isNull);

    await tester.tap(find.text(en.statsMonth));
    await settle(tester);
    expect(arrow(tester, Icons.chevron_right).onPressed, isNull);
    await tester.tap(find.byTooltip(en.statsPrevious));
    await settle(tester);
    expect(fromOf(repo), DateTime(2026, 4));
    expect(find.text('April 2026'), findsOneWidget);
    expect(bars(), findsNWidgets(30));

    await tester.tap(find.text(en.statsYear));
    await settle(tester);
    expect(fromOf(repo), DateTime(2026), reason: 'a period change resets');
    await tester.tap(find.byTooltip(en.statsPrevious));
    await settle(tester);
    expect(fromOf(repo), DateTime(2025));
    expect(find.text('2025'), findsOneWidget);
  });

  testWidgets('shows totals, saved split, finished count and top podcasts', (
    tester,
  ) async {
    await open(tester);
    expect(find.text(en.statsListened), findsOneWidget);
    expect(find.text('3 h 25 min'), findsOneWidget);
    expect(find.text(en.statsSavedTitle), findsOneWidget);
    expect(find.text('25 min'), findsOneWidget);
    expect(find.text('Faster playback: 20 min'), findsOneWidget);
    expect(find.text('Skipped intros and outros: 5 min'), findsOneWidget);
    expect(find.text('7 episodes finished'), findsOneWidget);
    expect(find.text(en.statsTopPodcasts), findsOneWidget);
    double top(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(top('Alpha'), lessThan(top('Bravo')));
    expect(top('Bravo'), lessThan(top('Charlie')));
    expect(find.text('2 h 10 min'), findsOneWidget);
    expect(find.text('1 h 10 min'), findsOneWidget);
    expect(find.text('28 min'), findsOneWidget);
    expect(find.byType(CoverImage), findsNWidgets(3));
    expect(find.text(en.statsEmpty), findsNothing);
  });

  testWidgets('one finished episode uses the singular', (tester) async {
    await open(
      tester,
      statsFor: (_, _) => const ListeningStats(episodesFinished: 1),
    );
    expect(find.text('1 episode finished'), findsOneWidget);
  });

  testWidgets('only the top 10 podcasts are listed', (tester) async {
    await open(
      tester,
      statsFor: (r, b) => ListeningStats(
        total: StatsTotals(listened: min(100)),
        buckets: bucketsOf(r, b),
        podcasts: [for (var i = 0; i < 12; i++) podcast('Show$i', 100 - i)],
      ),
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await settle(tester);
    expect(find.text('Show9'), findsOneWidget);
    expect(find.text('Show10'), findsNothing);
    expect(find.text('Show11'), findsNothing);
  });

  testWidgets(
    'an empty period explains that statistics start with this version, '
    'and the selector stays',
    (tester) async {
      await open(tester, statsFor: null);
      expect(find.text(en.statsEmpty), findsOneWidget);
      expect(find.text(en.statsEmptyHint), findsOneWidget);
      expect(bars(), findsNothing);
      expect(find.text(en.statsSavedTitle), findsNothing);
      expect(find.text(en.statsMonth), findsOneWidget);
      expect(find.byTooltip(en.statsPrevious), findsOneWidget);
    },
  );
}
