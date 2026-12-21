import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/stats/stats_screen.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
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
    trimSaved: min(4),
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
  await pumpApp(tester, FakePodcastRepository(), locale: locale, stats: repo);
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

BhcColors colorsOf(WidgetTester tester) =>
    BhcColors.of(tester.element(find.byType(StatsScreen)));

Color amberOf(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(StatsScreen))).colorScheme.primary;

List<Color> barColors(WidgetTester tester) => [
  for (final b in tester.widgetList<StatsBar>(bars())) b.color,
];

/// Every colour the screen paints with (text, icons, boxes) is not amber.
void expectNoAmber(WidgetTester tester) {
  final amber = amberOf(tester);
  final root = find.byType(StatsScreen);
  for (final t in tester.widgetList<Text>(
    find.descendant(of: root, matching: find.byType(Text)),
  )) {
    expect(t.style?.color, isNot(amber), reason: 'text ${t.data}');
  }
  for (final i in tester.widgetList<Icon>(
    find.descendant(of: root, matching: find.byType(Icon)),
  )) {
    expect(i.color, isNot(amber));
  }
  for (final d in tester.widgetList<DecoratedBox>(
    find.descendant(of: root, matching: find.byType(DecoratedBox)),
  )) {
    final deco = d.decoration;
    if (deco is BoxDecoration) expect(deco.color, isNot(amber));
  }
  for (final c in barColors(tester)) {
    expect(c, isNot(amber));
  }
  expect(
    find.descendant(of: root, matching: find.byType(LinearProgressIndicator)),
    findsNothing,
  );
}

DateTime? fromOf(FakeListeningStatsRepository r) => r.watched.last.$1.from;
DateTime? toOf(FakeListeningStatsRepository r) => r.watched.last.$1.to;

void main() {
  testWidgets('the time on files of My files is listed as "My files", with '
      'no cover of one of them', (tester) async {
    await open(
      tester,
      statsFor: (_, _) => ListeningStats(
        total: StatsTotals(listened: min(40)),
        podcasts: [
          PodcastStats(
            feedUrl: localFilesFeedUrl,
            title: 'my-files',
            imageUrl: Uri.file('/files/a.cover.jpg'),
            listened: min(30),
          ),
          podcast('Alpha', 10),
        ],
      ),
    );
    expect(find.text(en.myFilesTitle), findsOneWidget);
    expect(find.text('my-files'), findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    final covers = tester.widgetList<CoverImage>(find.byType(CoverImage));
    expect(covers.map((c) => c.url), [null, null]);
  });

  testWidgets('the You tab opens the statistics', (tester) async {
    final repo = FakeListeningStatsRepository();
    await pumpApp(
      tester,
      FakePodcastRepository([podcastOf('Alpha')]),
      stats: repo,
    );
    await openTab(tester, ShellTab.home);
    expect(find.byKey(const ValueKey('home-activity-stats')), findsOneWidget);
    expect(find.byIcon(Icons.bar_chart), findsOneWidget);
    await openHomeActivity(tester, 'stats');
    expect(find.byKey(const ValueKey('stats-title')), findsOneWidget);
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

  testWidgets('time saved by trimming is listed in Spanish', (tester) async {
    await open(tester, locale: 'es');
    expect(find.text('Silencios recortados: 4 min'), findsOneWidget);
  });

  testWidgets('time saved by trimming is listed in Catalan', (tester) async {
    await open(tester, locale: 'ca');
    expect(find.text('Silencis retallats: 4 min'), findsOneWidget);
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
    expect(find.text('29 min'), findsOneWidget);
    expect(find.text('Faster playback: 20 min'), findsOneWidget);
    expect(find.text('Skipped intros and outros: 5 min'), findsOneWidget);
    expect(find.text('Trimmed silences: 4 min'), findsOneWidget);
    expect(find.text('7 episodes finished'), findsOneWidget);
    expect(find.text(en.statsTopPodcasts), findsOneWidget);
    double top(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(top('Alpha'), lessThan(top('Bravo')));
    expect(top('Bravo'), lessThan(top('Charlie')));
    expect(find.text('2 h 10 min'), findsOneWidget);
    expect(find.text('1 h 10 min'), findsOneWidget);
    expect(find.text('29 min'), findsOneWidget);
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

  testWidgets('the hero is the total in display type with the period label', (
    tester,
  ) async {
    await open(
      tester,
      statsFor: (r, b) => ListeningStats(
        total: StatsTotals(listened: min(12 * 60 + 40)),
        buckets: bucketsOf(r, b),
      ),
    );
    final hero = find.byKey(const ValueKey('stats-hero'));
    expect(tester.widget<Text>(hero).data, '12 h 40 min');
    final style = tester.widget<Text>(hero).style!;
    expect(style.fontSize, greaterThanOrEqualTo(40));
    expect(style.fontFamily, BhcType.display);
    expect(style.color, colorsOf(tester).text);
    // The period label is right above it.
    expect(find.text('May 10 – May 16, 2026'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('May 10 – May 16, 2026')).dy,
      lessThan(tester.getTopLeft(hero).dy),
    );
  });

  testWidgets(
    'durations use the shared formatter: whole hours, minutes, none',
    (tester) async {
      await open(
        tester,
        statsFor: (r, b) => ListeningStats(
          total: StatsTotals(listened: min(120)),
          buckets: bucketsOf(r, b),
          episodesFinished: 1,
        ),
      );
      expect(find.text('2 h'), findsOneWidget);
      expect(find.text('Faster playback: 0 min'), findsOneWidget);
      expect(find.text('Trimmed silences: 0 min'), findsOneWidget);
    },
  );

  testWidgets('the period tabs: selected in the text colour, others muted', (
    tester,
  ) async {
    await open(tester);
    final colors = colorsOf(tester);
    Color? colorOf(String label) =>
        tester.widget<Text>(find.text(label)).style?.color;
    expect(colorOf(en.statsWeek), colors.text);
    expect(colorOf(en.statsMonth), colors.muted);
    expect(colorOf(en.statsYear), colors.muted);
    expect(colorOf(en.statsAllTime), colors.muted);
    await tester.tap(find.text(en.statsYear));
    await settle(tester);
    expect(colorOf(en.statsYear), colors.text);
    expect(colorOf(en.statsWeek), colors.muted);
    expect(find.byType(SegmentedButton<Object?>), findsNothing);
  });

  testWidgets('the current day bar is in the text colour, the rest muted', (
    tester,
  ) async {
    await open(tester);
    final colors = colorsOf(tester);
    final c = barColors(tester);
    expect(c, hasLength(7));
    // Wednesday 2026-05-13 is the fourth day of a Sunday-first week.
    expect(c[3], colors.text);
    for (final i in [0, 1, 2, 4, 5, 6]) {
      expect(c[i], colors.ringTrack, reason: 'bar $i');
    }
    expectNoAmber(tester);

    await tester.tap(find.byTooltip(en.statsPrevious));
    await settle(tester);
    expect(barColors(tester).toSet(), {colors.ringTrack});

    await tester.tap(find.byTooltip(en.statsNext));
    await tester.tap(find.text(en.statsMonth));
    await settle(tester);
    expect(barColors(tester).indexOf(colors.text), 12);
    expect(barColors(tester).where((x) => x == colors.text), hasLength(1));

    await tester.tap(find.text(en.statsYear));
    await settle(tester);
    expect(barColors(tester).indexOf(colors.text), 4);

    await tester.tap(find.text(en.statsAllTime));
    await settle(tester);
    expect(barColors(tester), [colors.ringTrack, colors.text]);
    expectNoAmber(tester);
  });

  testWidgets('the tiles: time saved with its split, episodes finished', (
    tester,
  ) async {
    await open(tester);
    final saved = find.byKey(const ValueKey('stats-saved-tile'));
    final finished = find.byKey(const ValueKey('stats-finished-tile'));
    expect(
      find.descendant(of: saved, matching: find.text(en.statsSavedTitle)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: saved, matching: find.text('29 min')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: saved,
        matching: find.text('Faster playback: 20 min'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: finished, matching: find.text('7 episodes finished')),
      findsOneWidget,
    );
    // One row: side by side.
    expect(tester.getTopLeft(saved).dy, tester.getTopLeft(finished).dy);
    expect(
      tester.getTopLeft(finished).dx,
      greaterThan(tester.getTopLeft(saved).dx),
    );
  });

  testWidgets('top podcasts: share bars proportional to the time', (
    tester,
  ) async {
    await open(tester);
    double width(String show) => tester
        .getSize(
          find.byKey(
            ValueKey(
              'stats-share-https://${show.toLowerCase()}.example.com/feed',
            ),
          ),
        )
        .width;
    final alpha = width('Alpha');
    expect(alpha, greaterThan(0));
    expect(width('Bravo') / alpha, closeTo(70 / 130, 0.01));
    expect(width('Charlie') / alpha, closeTo(28 / 130, 0.01));
    final bar = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('stats-share-https://alpha.example.com/feed')),
    );
    expect((bar.decoration as BoxDecoration).color, colorsOf(tester).muted);
  });

  testWidgets('the empty state has no amber and no chart', (tester) async {
    await open(tester, statsFor: null);
    expect(find.byType(StatsBar), findsNothing);
    expectNoAmber(tester);
  });
}
