import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<void> openPodcast(
  WidgetTester tester,
  Podcast podcast, {
  String locale = 'en',
  void Function(Podcast, Episode)? onTap,
  FakeEpisodeStateRepository? states,
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    locale: locale,
    onEpisodeTap: onTap,
    episodeStates: states,
  );
  await tester.tap(libraryPodcast(podcast.title));
  await tester.pumpAndSettle();
}

List<String> episodeTitles(WidgetTester tester) => tester
    .widgetList<ListTile>(find.byType(ListTile))
    .map((t) => (t.title! as Text).data!)
    .toList();

void main() {
  feedAddressTests();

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

  testWidgets('label is hidden when the title already says it', (tester) async {
    await openPodcast(
      tester,
      podcastOf(
        'Alpha',
        type: PodcastType.serial,
        episodes: [
          episodeOf('T13E12 - Puedes verlo todo', season: 13, number: 12),
          episodeOf('Puedes verlo todo', season: 13, number: 11),
        ],
      ),
      locale: 'es',
    );

    expect(find.text('Temporada 13, episodio 12'), findsNothing);
    expect(find.text('Temporada 13, episodio 11'), findsOneWidget);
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

    // One meta line: localized date, then the readable length.
    expect(
      find.text(
        '${DateFormat.yMMMd('en').format(DateTime.utc(2024, 3, 15))} · 1 h 2 min',
      ),
      findsOneWidget,
    );
    expect(find.text('5 min'), findsOneWidget);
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

  testWidgets('the play control calls the hook with podcast and episode', (
    tester,
  ) async {
    final calls = <(Podcast, Episode)>[];
    final podcast = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
    await openPodcast(tester, podcast, onTap: (p, e) => calls.add((p, e)));
    await tester.tap(
      find.byKey(ValueKey('play-${podcast.episodes.first.guid}')),
    );
    await tester.pump();

    expect(calls, hasLength(1));
    expect(calls.single.$1.title, 'Alpha');
    expect(calls.single.$2.title, 'Pilot');
  });

  group('mark all as unplayed (S3)', () {
    final alpha = podcastOf(
      'Alpha',
      episodes: [episodeOf('a1'), episodeOf('a2'), episodeOf('a3')],
    );
    final beta = Podcast(
      feedUrl: Uri.parse('https://example.com/beta.xml'),
      title: 'Beta',
      episodes: [episodeOf('b1')],
    );
    final played = EpisodeState(played: true, playedAt: DateTime.utc(2026));

    Future<FakeEpisodeStateRepository> openMenu(WidgetTester tester) async {
      final states = FakeEpisodeStateRepository()
        ..seed(alpha.feedUrl, 'a1', played)
        ..seed(
          alpha.feedUrl,
          'a2',
          const EpisodeState(position: Duration(minutes: 3)),
        )
        ..seed(beta.feedUrl, 'b1', played);
      await pumpApp(
        tester,
        FakePodcastRepository([alpha, beta]),
        episodeStates: states,
      );
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.moreOptions));
      await tester.pumpAndSettle();
      return states;
    }

    testWidgets('unplays every episode of this podcast and no other', (
      tester,
    ) async {
      final states = await openMenu(tester);
      await tester.tap(find.text(l10n.podcastMarkAllUnplayed));
      await tester.pumpAndSettle();

      expect(states.markUnplayedCalls.map((c) => c.$2).toSet(), {'a1', 'a2'});
      expect(await states.get(alpha.feedUrl, 'a1'), const EpisodeState());
      expect(await states.get(alpha.feedUrl, 'a2'), const EpisodeState());
      expect((await states.get(beta.feedUrl, 'b1')).played, isTrue);
      expect(find.text(l10n.podcastMarkedAllUnplayed(2)), findsOneWidget);
    });

    testWidgets('Undo puts back what each episode had', (tester) async {
      final states = await openMenu(tester);
      await tester.tap(find.text(l10n.podcastMarkAllUnplayed));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeArchivedUndo));
      await tester.pumpAndSettle();

      expect((await states.get(alpha.feedUrl, 'a1')).played, isTrue);
      expect(
        (await states.get(alpha.feedUrl, 'a2')).position,
        const Duration(minutes: 3),
      );
    });

    testWidgets('is disabled when no episode is played or started', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.moreOptions));
      await tester.pumpAndSettle();

      final item = tester.widget<PopupMenuItem<Object?>>(
        find.ancestor(
          of: find.text(l10n.podcastMarkAllUnplayed),
          matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
        ),
      );
      expect(item.enabled, isFalse);
    });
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
    // Asks first: nothing is removed until confirmed.
    expect(find.text(l10n.unsubscribeConfirmTitle('Alpha')), findsOneWidget);
    expect(repo.unsubscribeCalls, isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.unsubscribe),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      repo.unsubscribeCalls.single.toString(),
      'https://example.com/alpha.xml',
    );
    expect(find.text(l10n.homeEmptyLibrary), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
  });

  testWidgets('cancelling the unsubscribe confirmation keeps the podcast', (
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
    await tester.tap(
      find.text(
        MaterialLocalizations.of(tester.element(find.byType(AlertDialog)))
            .cancelButtonLabel,
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.unsubscribeCalls, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Alpha'), findsWidgets);
  });

  testWidgets('the menu has no podcast settings entry (the gear opens them)', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.moreOptions));
    await tester.pumpAndSettle();
    expect(find.text(l10n.folderMoveTo), findsOneWidget);
    expect(find.text(l10n.unsubscribe), findsOneWidget);
    expect(find.text(l10n.podcastMenuSettings), findsNothing);
  });

  group('listening state markers', () {
    final podcast = podcastOf(
      'Alpha',
      episodes: [
        episodeOf('done', duration: const Duration(minutes: 30)),
        episodeOf('half', duration: const Duration(minutes: 30)),
        episodeOf('fresh', duration: const Duration(minutes: 30)),
        episodeOf('nolen'),
      ],
    );

    final playedIcon = find.byWidgetPredicate(
      (w) => w is Icon && w.semanticLabel == l10n.episodePlayed,
    );

    Finder inTile(String title, Finder matching) => find.descendant(
      of: find.widgetWithText(ListTile, title),
      matching: matching,
    );

    // Played episodes are not in the default Unplayed tab.
    Future<void> showAll(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('tab-all')));
      await tester.pumpAndSettle();
    }

    testWidgets('played, in progress and untouched episodes', (tester) async {
      final states = FakeEpisodeStateRepository()
        ..seed(
          podcast.feedUrl,
          'done',
          EpisodeState(played: true, playedAt: DateTime.utc(2026)),
        )
        ..seed(
          podcast.feedUrl,
          'half',
          const EpisodeState(position: Duration(minutes: 10)),
        )
        ..seed(
          podcast.feedUrl,
          'nolen',
          const EpisodeState(position: Duration(seconds: 75)),
        );
      await openPodcast(tester, podcast, states: states);
      await showAll(tester);

      expect(inTile('done', playedIcon), findsOneWidget);
      expect(
        inTile('done', find.byType(LinearProgressIndicator)),
        findsNothing,
      );

      final bar = tester.widget<LinearProgressIndicator>(
        inTile('half', find.byType(LinearProgressIndicator)),
      );
      expect(bar.value, closeTo(1 / 3, 0.001));
      expect(inTile('half', find.text('20 min left')), findsOneWidget);
      expect(inTile('half', playedIcon), findsNothing);

      expect(
        inTile('fresh', find.byType(LinearProgressIndicator)),
        findsNothing,
      );
      expect(inTile('fresh', find.byIcon(Icons.check_circle)), findsNothing);
      expect(inTile('fresh', find.textContaining('left')), findsNothing);
      expect(inTile('fresh', find.text('30 min')), findsOneWidget);

      // Unknown duration: no bar, the listened time instead.
      expect(
        inTile('nolen', find.byType(LinearProgressIndicator)),
        findsNothing,
      );
      expect(
        inTile('nolen', find.text(l10n.episodeListened('1:15'))),
        findsOneWidget,
      );
      // Played: no length left to show beyond the total.
      expect(inTile('done', find.text('30 min')), findsOneWidget);
    });

    testWidgets('markers follow writes while the screen is open', (
      tester,
    ) async {
      final states = FakeEpisodeStateRepository();
      await openPodcast(tester, podcast, states: states);
      await showAll(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      await states.savePosition(
        podcast.feedUrl,
        'fresh',
        const Duration(minutes: 15),
      );
      await tester.pumpAndSettle();
      expect(inTile('fresh', find.text('15 min left')), findsOneWidget);

      await states.markPlayed(podcast.feedUrl, 'fresh');
      await tester.pumpAndSettle();
      expect(inTile('fresh', playedIcon), findsOneWidget);
      expect(
        inTile('fresh', find.byType(LinearProgressIndicator)),
        findsNothing,
      );
    });

    testWidgets('remaining time is localized and pluralized', (tester) async {
      for (final code in ['es', 'ca']) {
        final loc = lookupAppLocalizations(Locale(code));
        expect(loc.episodeRemaining(1), isNot(loc.episodeRemaining(2)));
        expect(loc.episodeRemaining(2), contains('2'));
        expect(loc.episodePlayed, isNot(l10n.episodePlayed));
      }
      expect(l10n.episodeRemaining(1), '1 min left');
      expect(l10n.episodeRemaining(20), '20 min left');
      expect(l10n.episodeTimeLeft('1 h 8 min'), '1 h 8 min left');
      for (final code in ['es', 'ca']) {
        final loc = lookupAppLocalizations(Locale(code));
        expect(loc.episodeTimeLeft('5 min'), contains('5 min'));
        expect(
          loc.episodeTimeLeft('5 min'),
          isNot(l10n.episodeTimeLeft('5 min')),
        );
      }
    });
  });

  group('archived episodes (S24)', () {
    final podcast = podcastOf(
      'Alpha',
      episodes: [
        episodeOf('a', publishedAt: DateTime.utc(2024, 3, 1)),
        episodeOf('b', publishedAt: DateTime.utc(2024, 2, 1)),
        episodeOf('c', publishedAt: DateTime.utc(2024, 1, 1)),
      ],
    );

    // The row menu opens on a long press (there is no per-row ⋯ button).
    Future<void> openMenuOf(WidgetTester tester, String title) async {
      await tester.longPress(find.widgetWithText(ListTile, title));
      await tester.pumpAndSettle();
    }

    // Show archived is an entry of the filter menu.
    Future<void> toggleArchived(WidgetTester tester) async {
      await tester.tap(find.byTooltip(l10n.podcastFilterMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.podcastShowArchived));
      await tester.pumpAndSettle();
    }

    testWidgets('archived episodes are hidden by default', (tester) async {
      final states = FakeEpisodeStateRepository({
        (podcast.feedUrl, 'b'): const EpisodeState(
          position: Duration(minutes: 3),
          archived: true,
        ),
      });
      await openPodcast(tester, podcast, states: states);

      expect(episodeTitles(tester), ['a', 'c']);
      expect(states.archiveCalls, isEmpty);
    });

    testWidgets('Show archived lists only the archived ones, with Unarchive; '
        'turning it off brings the normal list back', (tester) async {
      final states = FakeEpisodeStateRepository({
        (podcast.feedUrl, 'b'): const EpisodeState(archived: true),
      });
      await openPodcast(tester, podcast, states: states);

      await toggleArchived(tester);
      expect(episodeTitles(tester), ['b']);

      await openMenuOf(tester, 'b');
      expect(find.text(l10n.episodeMenuArchive), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuUnarchive));
      await tester.pumpAndSettle();
      expect(states.unarchiveCalls, [(podcast.feedUrl, 'b')]);
      expect(find.text(l10n.podcastNoArchived), findsOneWidget);

      await toggleArchived(tester);
      expect(episodeTitles(tester), ['a', 'b', 'c']);
    });

    testWidgets('with nothing archived the filter says so', (tester) async {
      await openPodcast(tester, podcast);
      await toggleArchived(tester);
      expect(episodeTitles(tester), isEmpty);
      expect(find.text(l10n.podcastNoArchived), findsOneWidget);
    });

    testWidgets('the episode menu archives: the episode leaves the list and '
        'its position and played state are kept', (tester) async {
      final states = FakeEpisodeStateRepository({
        (podcast.feedUrl, 'a'): const EpisodeState(
          position: Duration(minutes: 4),
        ),
      });
      await openPodcast(tester, podcast, states: states);

      await openMenuOf(tester, 'a');
      expect(find.text(l10n.episodeMenuUnarchive), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuArchive));
      await tester.pumpAndSettle();

      expect(states.archiveCalls, [(podcast.feedUrl, 'a')]);
      expect(episodeTitles(tester), ['b', 'c']);
      final kept = await states.get(podcast.feedUrl, 'a');
      expect(kept.position, const Duration(minutes: 4));
      expect(kept.played, isFalse);
    });

    testWidgets('a swipe archives with an Undo that brings it back', (
      tester,
    ) async {
      final states = FakeEpisodeStateRepository();
      await openPodcast(tester, podcast, states: states);

      await tester.drag(find.text('a'), const Offset(-800, 0));
      await tester.pumpAndSettle();

      expect(states.archiveCalls, [(podcast.feedUrl, 'a')]);
      expect(episodeTitles(tester), ['b', 'c']);
      expect(find.text(l10n.episodeArchived), findsOneWidget);

      await tester.tap(find.text(l10n.episodeArchivedUndo));
      await tester.pumpAndSettle();
      expect(states.unarchiveCalls, [(podcast.feedUrl, 'a')]);
      expect(episodeTitles(tester), ['a', 'b', 'c']);
    });

    testWidgets('swipe-archive, then Unarchive from the Show archived list: '
        'the episode is back in the normal list (R1-002)', (tester) async {
      final states = FakeEpisodeStateRepository();
      await openPodcast(tester, podcast, states: states);

      await tester.drag(find.text('a'), const Offset(-800, 0));
      await tester.pumpAndSettle();
      expect(episodeTitles(tester), ['b', 'c']);

      await toggleArchived(tester);
      expect(episodeTitles(tester), ['a']);
      await openMenuOf(tester, 'a');
      await tester.tap(find.text(l10n.episodeMenuUnarchive));
      await tester.pumpAndSettle();
      expect(episodeTitles(tester), isEmpty);

      await toggleArchived(tester);
      expect(episodeTitles(tester), ['a', 'b', 'c']);
    });

    testWidgets('an unarchive from elsewhere (player menu, sync) while the '
        'screen is open brings a swiped episode back', (tester) async {
      final states = FakeEpisodeStateRepository();
      await openPodcast(tester, podcast, states: states);

      await tester.drag(find.text('a'), const Offset(-800, 0));
      await tester.pumpAndSettle();
      expect(episodeTitles(tester), ['b', 'c']);

      await states.unarchive(podcast.feedUrl, 'a');
      await tester.pumpAndSettle();
      expect(episodeTitles(tester), ['a', 'b', 'c']);
    });

    testWidgets('a swipe does not play or queue anything', (tester) async {
      final taps = <String>[];
      await openPodcast(tester, podcast, onTap: (p, e) => taps.add(e.guid));
      await tester.drag(find.text('b'), const Offset(-800, 0));
      await tester.pumpAndSettle();
      expect(taps, isEmpty);
    });
  });
}

void feedAddressTests() {
  Future<List<String>> copyFeedAddress(
    WidgetTester tester,
    Podcast podcast,
    String locale,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final loc = lookupAppLocalizations(Locale(locale));
    await pumpApp(tester, FakePodcastRepository([podcast]), locale: locale);
    await tester.tap(find.text(podcast.title));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(loc.moreOptions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(loc.podcastCopyFeedAddress));
    await tester.pumpAndSettle();
    expect(find.text(loc.podcastFeedAddressCopied), findsOneWidget);
    return copied;
  }

  testWidgets('menu copies the feed address and confirms (es)', (tester) async {
    final copied = await copyFeedAddress(tester, podcastOf('Alpha'), 'es');
    expect(copied, ['https://example.com/alpha.xml']);
    expect(find.text('Dirección del feed copiada'), findsOneWidget);
  });

  testWidgets('menu copies the feed address without user:password@', (
    tester,
  ) async {
    final podcast = Podcast(
      feedUrl: Uri.parse('https://user:secret@example.com/private.xml?t=1'),
      title: 'Private',
      type: PodcastType.episodic,
      episodes: const [],
    );
    final copied = await copyFeedAddress(tester, podcast, 'es');
    expect(copied, ['https://example.com/private.xml?t=1']);
  });
}
