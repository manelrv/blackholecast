import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_external_link_opener.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

/// The creator support link (`podcast:funding`, D23, S3) on the podcast
/// screen and in the episode notes sheet.
void main() {
  final en = l('en');
  const url = 'https://example.com/donate?ref=feed';

  Podcast podcast({String? fundingUrl, String? text}) => Podcast(
    feedUrl: Uri.parse('https://example.com/alpha.xml'),
    title: 'Alpha',
    fundingUrl: fundingUrl,
    fundingText: text,
    episodes: [
      Episode(
        guid: 'Pilot',
        title: 'Pilot',
        description: 'Some notes',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      ),
    ],
  );

  final row = find.byKey(const ValueKey('support-link'));

  Future<FakeExternalLinkOpener> open(
    WidgetTester tester,
    Podcast p, {
    bool succeeds = true,
    String locale = 'en',
  }) async {
    final opener = FakeExternalLinkOpener(succeeds: succeeds);
    await pumpApp(
      tester,
      FakePodcastRepository([p]),
      locale: locale,
      overrides: [externalLinkOpenerProvider.overrideWithValue(opener)],
    );
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    return opener;
  }

  group('podcast screen', () {
    testWidgets('shows "Support this podcast" with the feed text and opens '
        'the exact url externally', (tester) async {
      final opener = await open(
        tester,
        podcast(fundingUrl: url, text: 'Buy us a coffee'),
      );
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text(en.podcastSupport)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Buy us a coffee')),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(opener.opened, [url], reason: 'no parameters added');
    });

    testWidgets('the opener gets the url string exactly as stored', (
      tester,
    ) async {
      const raw = 'https://creator.test/donate?next=%2fmember&sig=AbC123';
      final opener = await open(tester, podcast(fundingUrl: raw));
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(opener.opened, [raw]);
    });

    testWidgets('without text only the title shows', (tester) async {
      await open(tester, podcast(fundingUrl: url));
      expect(
        find.descendant(of: row, matching: find.text(en.podcastSupport)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.byType(Text)),
        findsOneWidget,
      );
    });

    testWidgets('no funding: no row', (tester) async {
      await open(tester, podcast());
      expect(row, findsNothing);
      expect(find.text(en.podcastSupport), findsNothing);
    });

    testWidgets('a link that cannot be opened says so', (tester) async {
      final opener = await open(
        tester,
        podcast(fundingUrl: url),
        succeeds: false,
      );
      await tester.tap(row);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(opener.opened, [url]);
      expect(find.text(en.podcastSupportOpenFailed), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('is translated ($locale)', (tester) async {
        await open(tester, podcast(fundingUrl: url), locale: locale);
        final t = l(locale);
        expect(t.podcastSupport, isNot(en.podcastSupport));
        expect(find.text(t.podcastSupport), findsOneWidget);
      });
    }
  });

  group('episode notes sheet', () {
    Future<FakeExternalLinkOpener> sheet(WidgetTester tester, Podcast p) async {
      final opener = await open(tester, p);
      await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tab-all')));
      await tester.pumpAndSettle();
      await tester.longPress(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.episodeMenuDetails));
      await tester.pumpAndSettle();
      return opener;
    }

    testWidgets('has the row too, and it opens the url', (tester) async {
      final opener = await sheet(
        tester,
        podcast(fundingUrl: url, text: 'Support the show'),
      );
      final inSheet = find.descendant(
        of: find.byType(EpisodeDetailScreen),
        matching: row,
      );
      expect(inSheet, findsOneWidget);
      expect(find.text('Support the show'), findsWidgets);
      await tester.tap(inSheet);
      await tester.pumpAndSettle();
      expect(opener.opened, [url]);
    });

    testWidgets('no funding: no row in the sheet', (tester) async {
      await sheet(tester, podcast());
      expect(
        find.descendant(
          of: find.byType(EpisodeDetailScreen),
          matching: find.text(en.podcastSupport),
        ),
        findsNothing,
      );
    });
  });
}
