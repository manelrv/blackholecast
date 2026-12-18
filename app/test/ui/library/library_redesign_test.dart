import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/library/continue_listening_row.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/widgets/hairline_rule.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:blackholecast/ui/widgets/screen_header.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final _date = DateTime(2026, 11, 24);
final _en = lookupAppLocalizations(const Locale('en'));

Future<void> _pumpHeader(WidgetTester tester, String locale) =>
    tester.pumpWidget(
      MaterialApp(
        locale: Locale(locale),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: BhcTheme.dark(),
        home: Scaffold(
          body: ScreenHeader(
            title: lookupAppLocalizations(Locale(locale)).libraryTitle,
            titleKey: const ValueKey('library-title'),
            date: _date,
            dateKey: const ValueKey('library-date-line'),
          ),
        ),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Podcast _withProgress(
  String name,
  Duration length, {
  String episode = 'ep',
  String? longTitle,
}) => podcastOf(
  name,
  episodes: [episodeOf(longTitle ?? episode, duration: length)],
);

FakeEpisodeStateRepository _started(List<(Podcast, Duration)> items) {
  final states = FakeEpisodeStateRepository();
  for (final (p, position) in items) {
    states.seed(
      p.feedUrl,
      p.episodes.first.guid,
      EpisodeState(position: position),
    );
  }
  return states;
}

void main() {
  group('header', () {
    for (final (locale, title, line) in [
      ('en', 'Library', 'TUE, NOV 24'),
      ('es', 'Biblioteca', 'MAR, 24 NOV'),
      ('ca', 'Biblioteca', 'DT., 24 DE NOV.'),
    ]) {
      testWidgets('shows "$title" in Space Grotesk and the $locale date line, '
          'compact and without a rule', (tester) async {
        await _pumpHeader(tester, locale);
        final titleText = tester.widget<Text>(
          find.byKey(const ValueKey('library-title')),
        );
        expect(titleText.data, title);
        expect(titleText.style?.fontFamily, 'SpaceGrotesk');
        expect(titleText.style?.fontSize, inInclusiveRange(28, 32));
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('library-date-line')))
              .data,
          line,
        );
        expect(find.byType(HairlineRule), findsNothing);
        expect(
          find.text(lookupAppLocalizations(Locale(locale)).appTitle),
          findsNothing,
        );
        expect(tester.getSize(find.byType(ScreenHeader)).height, lessThan(64));
      });
    }

    testWidgets('the date line moves to the next day at midnight', (
      tester,
    ) async {
      var now = DateTime(2026, 11, 24, 23, 59);
      await pumpApp(
        tester,
        FakePodcastRepository([podcastOf('Alpha')]),
        overrides: [
          libraryClockProvider.overrideWithValue(() => now),
          homeClockProvider.overrideWithValue(() => now),
        ],
      );
      String dateLine() => tester
          .widget<Text>(find.byKey(const ValueKey('library-date-line')))
          .data!;
      expect(dateLine(), 'TUE, NOV 24');

      now = now.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 1));

      expect(dateLine(), 'WED, NOV 25');
    });

    testWidgets('the library screen shows the title and the app name nowhere '
        'in the header', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('library-title'))).data,
        _en.libraryTitle,
      );
      expect(find.text(_en.appTitle), findsNothing);
      expect(find.byKey(const ValueKey('library-date-line')), findsOneWidget);
    });

    testWidgets('the date line follows the locale on the screen', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([podcastOf('Alpha')]),
        locale: 'es',
      );
      final es = lookupAppLocalizations(const Locale('es'));
      expect(find.text(es.librarySubscriptionsHeader(1)), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('library-title'))).data,
        'Biblioteca',
      );
    });
  });

  group('continue listening', () {
    const longTitle =
        'A very long episode title that needs two lines to be read in full '
        'on a phone';
    final alpha = _withProgress(
      'Alpha',
      const Duration(hours: 2),
      longTitle: longTitle,
    );
    final beta = _withProgress('Beta', const Duration(minutes: 40));

    testWidgets('the hero is the most recent: full title in two lines, '
        'podcast, progress, time left and a play button that resumes', (
      tester,
    ) async {
      _phone(tester);
      final taps = <(Podcast, Episode)>[];
      final states = _started([
        (beta, const Duration(minutes: 10)),
        (alpha, const Duration(minutes: 4)),
      ]);
      await pumpApp(
        tester,
        FakePodcastRepository([alpha, beta]),
        episodeStates: states,
        onEpisodeTap: (p, e) => taps.add((p, e)),
        tab: ShellTab.home,
      );
      final hero = find.byType(ContinueListeningHero);
      expect(hero, findsOneWidget);
      // Most recently changed state first: alpha was seeded last.
      expect(
        tester.widget<ContinueListeningHero>(hero).episode.title,
        longTitle,
      );
      final title = tester.widget<Text>(
        find.descendant(of: hero, matching: find.text(longTitle)),
      );
      expect(title.maxLines, 2);
      expect(title.style?.fontFamily, 'SpaceGrotesk');
      expect(
        find.descendant(of: hero, matching: find.text('Alpha')),
        findsOneWidget,
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: hero,
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      expect(bar.value, closeTo(4 / 120, 0.001));
      expect(bar.minHeight, lessThanOrEqualTo(4));
      expect(bar.color, Theme.of(tester.element(hero)).colorScheme.primary);
      expect(
        find.descendant(
          of: hero,
          matching: find.text(_en.libraryTimeLeft(1, 56)),
        ),
        findsOneWidget,
      );
      expect(_en.libraryTimeLeft(1, 56), '1 h 56 min');
      // The cover is large, with the tile radius.
      expect(
        tester.getSize(
          find.descendant(of: hero, matching: find.byType(ClipRRect)).first,
        ),
        const Size(128, 128),
      );

      await tester.tap(find.byKey(const ValueKey('continue-hero-play')));
      await tester.pumpAndSettle();
      expect(taps.map((t) => t.$2.guid), [longTitle]);
    });

    testWidgets('the play button is the only amber control of the library', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([alpha, beta]),
        episodeStates: _started([
          (alpha, const Duration(minutes: 4)),
          (beta, const Duration(minutes: 10)),
        ]),
        tab: ShellTab.home,
      );
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.byType(OrbitRing), findsNothing);
    });

    for (final (left, text) in [
      (const Duration(hours: 1, minutes: 56), '1 h 56 min'),
      (const Duration(hours: 2), '2 h'),
      (const Duration(minutes: 12), '12 min'),
      (const Duration(seconds: 30), '< 1 min'),
    ]) {
      testWidgets('remaining time $left reads "$text" (en)', (tester) async {
        final p = _withProgress('Gamma', const Duration(hours: 3));
        await pumpApp(
          tester,
          FakePodcastRepository([p]),
          episodeStates: _started([(p, const Duration(hours: 3) - left)]),
          tab: ShellTab.home,
        );
        expect(find.text(text), findsOneWidget);
      });
    }

    for (final (locale, text) in [('es', '1 h 56 min'), ('ca', '1 h 56 min')]) {
      testWidgets('remaining time is formatted in $locale', (tester) async {
        final p = _withProgress('Gamma', const Duration(hours: 3));
        await pumpApp(
          tester,
          FakePodcastRepository([p]),
          locale: locale,
          episodeStates: _started([(p, const Duration(hours: 1, minutes: 4))]),
          tab: ShellTab.home,
        );
        expect(find.text(text), findsOneWidget);
      });
    }

    testWidgets('smaller cards follow the hero in order, each with a progress '
        'bar, two title lines and time left', (tester) async {
      _phone(tester);
      final gamma = _withProgress('Gamma', const Duration(minutes: 60));
      final states = _started([
        (gamma, const Duration(minutes: 15)),
        (beta, const Duration(minutes: 10)),
        (alpha, const Duration(minutes: 4)),
      ]);
      await pumpApp(
        tester,
        FakePodcastRepository([alpha, beta, gamma]),
        episodeStates: states,
        tab: ShellTab.home,
      );
      final cards = tester
          .widgetList<ContinueListeningCard>(find.byType(ContinueListeningCard))
          .toList();
      expect(cards.map((c) => c.podcast.title), ['Beta', 'Gamma']);
      final beta0 = find.byWidget(
        tester.widget(
          find.byWidgetPredicate(
            (w) => w is ContinueListeningCard && w.podcast.title == 'Gamma',
          ),
        ),
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: beta0,
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      expect(bar.value, closeTo(0.25, 0.001));
      expect(
        bar.backgroundColor,
        BhcColors.of(tester.element(beta0)).ringTrack,
      );
      expect(
        find.descendant(
          of: beta0,
          matching: find.text(_en.libraryTimeLeft(0, 45)),
        ),
        findsOneWidget,
      );
      final title = tester.widget<Text>(
        find.descendant(of: beta0, matching: find.text('ep')),
      );
      expect(title.maxLines, 2);
      expect(title.style?.fontFamily, 'SpaceGrotesk');
      expect(find.byType(OrbitRing), findsNothing);
      expect(find.byType(PopupMenuButton<Object>), findsNothing);
    });
  });

  group('subscriptions grid', () {
    testWidgets('three columns of covers at 390 wide with a one-line title '
        'below each', (tester) async {
      _phone(tester);
      final pods = [
        for (final n in ['Alpha', 'Bravo', 'Charlie', 'Delta'])
          podcastOf('$n with a rather long podcast title that overflows'),
      ];
      await pumpApp(tester, FakePodcastRepository(pods));
      final tops = [
        for (final p in pods) tester.getTopLeft(libraryPodcast(p.title)),
      ];
      // Three in the first row, the fourth wraps to a second row.
      expect(tops[0].dy, tops[1].dy);
      expect(tops[1].dy, tops[2].dy);
      expect(tops[3].dy, greaterThan(tops[0].dy));
      expect(tops[3].dx, tops[0].dx);
      expect(tops[0].dx, lessThan(tops[1].dx));
      expect(tops[1].dx, lessThan(tops[2].dx));
      final cell = tester.getSize(libraryPodcast(pods[0].title));
      expect(cell.width, closeTo((390 - 48 - 24) / 3, 0.5));
      final title = tester.widget<Text>(
        find.descendant(
          of: libraryPodcast(pods[0].title),
          matching: find.text(pods[0].title),
        ),
      );
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(find.text(_en.librarySubscriptionsHeader(4)), findsOneWidget);
      expect(find.byType(OrbitRing), findsNothing);
    });

    testWidgets('the new-episode dot shows for a recent untouched episode '
        'only, in the text color (not amber)', (tester) async {
      final handle = tester.ensureSemantics();
      final now = DateTime.now().toUtc();
      final fresh = podcastOf(
        'Fresh',
        episodes: [
          episodeOf('f', publishedAt: now.subtract(const Duration(days: 1))),
        ],
      );
      final stale = podcastOf(
        'Stale',
        episodes: [
          episodeOf('s', publishedAt: now.subtract(const Duration(days: 30))),
        ],
      );
      final played = podcastOf(
        'Played',
        episodes: [
          episodeOf('p', publishedAt: now.subtract(const Duration(days: 1))),
        ],
      );
      final states = FakeEpisodeStateRepository()
        ..seed(played.feedUrl, 'p', const EpisodeState(played: true));
      await pumpApp(
        tester,
        FakePodcastRepository([fresh, stale, played]),
        episodeStates: states,
      );
      Finder dot(Podcast p) => find.descendant(
        of: libraryPodcast(p.title),
        matching: find.byKey(const ValueKey('new-episode-dot')),
      );
      expect(dot(fresh), findsOneWidget);
      expect(dot(stale), findsNothing);
      expect(dot(played), findsNothing);
      final decoration =
          tester.widget<Container>(dot(fresh)).decoration! as BoxDecoration;
      final colors = BhcColors.of(tester.element(dot(fresh)));
      expect(decoration.color, colors.text);
      expect(
        decoration.color,
        isNot(Theme.of(tester.element(dot(fresh))).colorScheme.primary),
      );
      expect(
        tester.getSemantics(libraryPodcast(fresh.title)).label,
        contains(_en.libraryNewEpisode),
      );
      expect(
        tester.getSemantics(libraryPodcast(stale.title)).label,
        isNot(contains(_en.libraryNewEpisode)),
      );

      // Starting the episode removes the dot live.
      await states.savePosition(fresh.feedUrl, 'f', const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(dot(fresh), findsNothing);
      handle.dispose();
    });

    testWidgets('no hairlines frame the grid', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      expect(find.byType(HairlineRule), findsNothing);
    });

    testWidgets('empty library shows the compact header and the import '
        'action', (tester) async {
      await pumpApp(tester, FakePodcastRepository());
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      expect(find.text(_en.opmlImportAction), findsOneWidget);
    });
  });
}
