import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/library/library_screen.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/widgets/hairline_rule.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:blackholecast/ui/widgets/ring_badge.dart';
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

Future<void> _pumpMasthead(WidgetTester tester, String locale) =>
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
        home: Scaffold(body: LibraryMasthead(date: _date)),
      ),
    );

void main() {
  group('masthead', () {
    for (final (locale, line) in [
      ('en', 'TUE, NOV 24'),
      ('es', 'MAR, 24 NOV'),
      ('ca', 'DT., 24 DE NOV.'),
    ]) {
      testWidgets('shows the Space Grotesk title and the $locale date line', (
        tester,
      ) async {
        await _pumpMasthead(tester, locale);
        final l10n = lookupAppLocalizations(Locale(locale));

        final title = tester.widget<Text>(
          find.byKey(const ValueKey('library-title')),
        );
        expect(title.data, l10n.appTitle);
        expect(title.style?.fontFamily, 'SpaceGrotesk');
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('library-date-line')))
              .data,
          line,
        );
        expect(
          tester
              .widgetList<HairlineRule>(find.byType(HairlineRule))
              .single
              .masthead,
          isTrue,
        );
        // The history and settings actions moved to the You tab.
        expect(find.byTooltip(l10n.historyTitle), findsNothing);
        expect(find.byTooltip(l10n.settingsTitle), findsNothing);
      });
    }
  });

  group('library list', () {
    final alpha = podcastOf(
      'Alpha',
      author: 'Al',
      episodes: [episodeOf('a'), episodeOf('b')],
    );
    final empty = podcastOf('Empty');
    final l10n = lookupAppLocalizations(const Locale('en'));

    testWidgets('the screen shows a localized date line', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha]), locale: 'es');
      final es = lookupAppLocalizations(const Locale('es'));
      expect(find.text(es.librarySubscriptionsHeader(1)), findsOneWidget);
      expect(find.byKey(const ValueKey('library-date-line')), findsOneWidget);
    });

    testWidgets('hairlines frame the subscription rows', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha, empty]));
      final rules = tester
          .widgetList<HairlineRule>(find.byType(HairlineRule))
          .where((r) => !r.masthead);
      // One above the list and one under each of the two rows.
      expect(rules, hasLength(3));
      expect(find.text(l10n.librarySubscriptionsHeader(2)), findsOneWidget);
    });

    testWidgets('rows carry no ring badge until a new-episode count exists '
        '(accent rule)', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha, empty]));
      expect(find.byType(RingBadge), findsNothing);
    });

    testWidgets('continue card ring value is the progress', (tester) async {
      final states = FakeEpisodeStateRepository()
        ..seed(
          alpha.feedUrl,
          'a',
          const EpisodeState(position: Duration(minutes: 15)),
        );
      final withLength = podcastOf(
        'Alpha',
        author: 'Al',
        episodes: [episodeOf('a', duration: const Duration(minutes: 60))],
      );
      await pumpApp(
        tester,
        FakePodcastRepository([withLength]),
        episodeStates: states,
      );
      final ring = tester.widget<OrbitRing>(find.byType(OrbitRing));
      expect(ring.value, closeTo(0.25, 0.001));
      expect(ring.borderRadius, isNotNull);
    });

    testWidgets(
      'continue card titles are Space Grotesk and the row is no taller '
      'than its cards (device check)',
      (tester) async {
        final states = FakeEpisodeStateRepository()
          ..seed(
            alpha.feedUrl,
            'a',
            const EpisodeState(position: Duration(minutes: 15)),
          );
        final withLength = podcastOf(
          'Alpha',
          author: 'Al',
          episodes: [episodeOf('a', duration: const Duration(minutes: 60))],
        );
        await pumpApp(
          tester,
          FakePodcastRepository([withLength]),
          episodeStates: states,
        );
        final title = tester.widget<Text>(find.text('a').first);
        expect(title.style?.fontFamily, 'SpaceGrotesk');
        final row = tester.getSize(
          find.ancestor(
            of: find.byType(OrbitRing),
            matching: find.byType(SingleChildScrollView),
          ),
        );
        final card = tester.getSize(
          find
              .ancestor(
                of: find.byType(OrbitRing),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect(row.height - card.height, lessThanOrEqualTo(8));
      },
    );

    testWidgets('empty library keeps the masthead and the import action', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository());
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      expect(find.text(l10n.opmlImportAction), findsOneWidget);
      expect(find.byType(RingBadge), findsNothing);
    });
  });
}
