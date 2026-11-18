import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<void> openPodcast(
  WidgetTester tester,
  Podcast podcast, {
  String locale = 'en',
  void Function(Podcast, Episode)? onTap,
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    locale: locale,
    onEpisodeTap: onTap,
  );
  await tester.tap(find.widgetWithText(ListTile, podcast.title));
  await tester.pumpAndSettle();
}

List<String> episodeTitles(WidgetTester tester) => tester
    .widgetList<ListTile>(find.byType(ListTile))
    .map((t) => (t.title! as Text).data!)
    .toList();

void main() {
  testWidgets('header shows title and author', (tester) async {
    await openPodcast(tester, podcastOf('Alpha', author: 'Al'));

    expect(find.text('Alpha'), findsWidgets);
    expect(find.text('Al'), findsOneWidget);
  });

  testWidgets('episodic podcast: newest first, undated last', (tester) async {
    await openPodcast(
      tester,
      podcastOf(
        'Alpha',
        episodes: [
          episodeOf('old', publishedAt: DateTime.utc(2020, 1, 1)),
          episodeOf('undated'),
          episodeOf('new', publishedAt: DateTime.utc(2024, 1, 1)),
        ],
      ),
    );

    expect(episodeTitles(tester), ['new', 'old', 'undated']);
  });

  testWidgets('serial podcast: by season then number, ascending', (
    tester,
  ) async {
    await openPodcast(
      tester,
      podcastOf(
        'Alpha',
        type: PodcastType.serial,
        episodes: [
          episodeOf('s2e1', season: 2, number: 1),
          episodeOf('s1e2', season: 1, number: 2),
          episodeOf('s1e1', season: 1, number: 1),
        ],
      ),
    );

    expect(episodeTitles(tester), ['s1e1', 's1e2', 's2e1']);
  });

  testWidgets('labels: numberDisplay wins, else season and number', (
    tester,
  ) async {
    await openPodcast(
      tester,
      podcastOf(
        'Alpha',
        type: PodcastType.serial,
        episodes: [
          episodeOf('a', season: 1, number: 1, numberDisplay: 'Bonus 7'),
          episodeOf('b', season: 2, number: 5),
          episodeOf('c', number: 5.5),
          episodeOf('d', season: 3),
          episodeOf('e'),
        ],
      ),
    );

    expect(find.text('Bonus 7'), findsOneWidget);
    expect(find.text(l10n.episodeSeasonNumber(2, '5')), findsOneWidget);
    expect(find.text(l10n.episodeNumber('5.5')), findsOneWidget);
    expect(find.text(l10n.episodeSeason(3)), findsOneWidget);
    // numberDisplay replaces the numeric label.
    expect(find.text(l10n.episodeSeasonNumber(1, '1')), findsNothing);
  });

  testWidgets('shows the localized date and the duration', (tester) async {
    await openPodcast(
      tester,
      podcastOf(
        'Alpha',
        episodes: [
          episodeOf(
            'long',
            publishedAt: DateTime.utc(2024, 3, 15, 12),
            duration: const Duration(hours: 1, minutes: 2, seconds: 3),
          ),
          episodeOf('short', duration: const Duration(minutes: 5, seconds: 9)),
        ],
      ),
    );

    expect(
      find.text(DateFormat.yMMMd('en').format(DateTime.utc(2024, 3, 15))),
      findsOneWidget,
    );
    expect(find.text('1:02:03'), findsOneWidget);
    expect(find.text('5:09'), findsOneWidget);
  });

  for (final code in ['es', 'ca']) {
    testWidgets('date follows the locale ($code)', (tester) async {
      await initializeDateFormatting(code);
      await openPodcast(
        tester,
        podcastOf(
          'Alpha',
          episodes: [
            episodeOf('x', publishedAt: DateTime.utc(2024, 3, 15, 12)),
          ],
        ),
        locale: code,
      );

      expect(
        find.text(DateFormat.yMMMd(code).format(DateTime.utc(2024, 3, 15))),
        findsOneWidget,
      );
    });
  }

  testWidgets('tapping an episode calls the hook with podcast and episode', (
    tester,
  ) async {
    final calls = <(Podcast, Episode)>[];
    final podcast = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
    await openPodcast(tester, podcast, onTap: (p, e) => calls.add((p, e)));
    await tester.tap(find.text('Pilot'));
    await tester.pump();

    expect(calls, hasLength(1));
    expect(calls.single.$1.title, 'Alpha');
    expect(calls.single.$2.title, 'Pilot');
  });

  testWidgets('unsubscribe returns to the library and removes the podcast', (
    tester,
  ) async {
    final repo = FakePodcastRepository([podcastOf('Alpha')]);
    await pumpApp(tester, repo);
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.moreOptions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.unsubscribe));
    await tester.pumpAndSettle();

    expect(
      repo.unsubscribeCalls.single.toString(),
      'https://example.com/alpha.xml',
    );
    expect(find.text(l10n.homeEmptyLibrary), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
  });
}
