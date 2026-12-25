import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_history_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/pump_app.dart';

/// I25: History as the third segment of the Library switch (Podcasts · Radio ·
/// Historial), design/library-history/04.

AppLocalizations lang(String code) => lookupAppLocalizations(Locale(code));
final en = lang('en');

/// Local noon of 2026-05-10: "today" for the Library under test.
final now = DateTime(2026, 5, 10, 12);

HistoryEntry entry(
  String podcast,
  String guid,
  DateTime listenedAt, {
  String? title,
  Uri? feed,
}) => HistoryEntry(
  feedUrl: feed ?? Uri.parse('https://${podcast.toLowerCase()}.example.com/f'),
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

Future<void> snackBarGone(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

final switchKey = find.byKey(const ValueKey('library-section'));
Finder segment(String label) =>
    find.descendant(of: switchKey, matching: find.text(label));

void phone(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 700);
  addTearDown(tester.view.reset);
}

Future<({FakeHistoryRepository history, FakeEpisodePlayer player})> openLibrary(
  WidgetTester tester, {
  List<HistoryEntry> entries = const [],
  String? stored = 'history',
  MemoryLibrarySectionStore? store,
  String locale = 'en',
}) async {
  final history = FakeHistoryRepository(entries);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    history: history,
    player: player,
    locale: locale,
    librarySectionStore: store ?? MemoryLibrarySectionStore(stored),
    overrides: [libraryClockProvider.overrideWithValue(() => now)],
  );
  await settle(tester);
  return (history: history, player: player);
}

void main() {
  group('the switch', () {
    testWidgets('has Podcasts, Radio and Historial, each with its icon', (
      tester,
    ) async {
      // The test font is about twice as wide as a real one: a window as wide
      // as the switch gets (480 dp) shows the icons.
      phone(tester, 700);
      await openLibrary(tester, stored: null);
      for (final label in [
        en.librarySectionPodcasts,
        en.librarySectionRadio,
        en.historyTitle,
      ]) {
        expect(segment(label), findsOneWidget);
      }
      for (final icon in [Icons.mic_none, Icons.radio, Icons.history]) {
        expect(
          find.descendant(of: switchKey, matching: find.byIcon(icon)),
          findsOneWidget,
        );
      }
      // Podcasts stays the section a fresh device opens on.
      expect(find.text(en.homeEmptyLibrary), findsOneWidget);
    });

    testWidgets('Podcasts and Radio still switch as before', (tester) async {
      final store = MemoryLibrarySectionStore();
      await openLibrary(tester, store: store);
      await tester.tap(segment(en.librarySectionRadio));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('radio-featured-header')), findsOne);
      await tester.tap(segment(en.librarySectionPodcasts));
      await tester.pumpAndSettle();
      expect(find.text(en.homeEmptyLibrary), findsOneWidget);
      expect(store.writes, [LibrarySection.radio, LibrarySection.podcasts]);
    });

    testWidgets('choosing Historial shows the history inside Library and '
        'remembers it', (tester) async {
      final store = MemoryLibrarySectionStore();
      await openLibrary(
        tester,
        store: store,
        entries: [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
      );
      expect(find.text('Episode a1'), findsNothing);
      await tester.tap(segment(en.historyTitle));
      await tester.pumpAndSettle();
      expect(store.writes, [LibrarySection.history]);
      expect(store.value, 'history');
      expect(find.text('Episode a1'), findsOneWidget);
      expect(find.text(en.historyToday), findsOneWidget);
      expect(find.textContaining('Alpha · 9:00'), findsOneWidget);
      // Still the Library: its header and switch; no History screen chrome,
      // no My files row, no subscriptions.
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      expect(find.byKey(const ValueKey('history-title')), findsNothing);
      expect(find.byType(HistoryScreen), findsNothing);
      expect(find.byKey(const ValueKey('my-files-entry')), findsNothing);
      expect(find.byKey(const ValueKey('subscriptions-header')), findsNothing);
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('a reopened Library opens on Historial', (tester) async {
      final store = MemoryLibrarySectionStore('history');
      await openLibrary(
        tester,
        store: store,
        entries: [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
      );
      expect(find.text('Episode a1'), findsOneWidget);
      await tester.tap(segment(en.librarySectionPodcasts));
      await tester.pumpAndSettle();
      expect(find.text('Episode a1'), findsNothing);
      expect(store.writes, [LibrarySection.podcasts]);
    });

    testWidgets('a value no version knows opens on Podcasts', (tester) async {
      await openLibrary(tester, stored: 'archive');
      expect(find.text(en.homeEmptyLibrary), findsOneWidget);
    });
  });

  group('the Historial section', () {
    testWidgets('shows the empty state, without search or menus', (
      tester,
    ) async {
      await openLibrary(tester);
      expect(find.text(en.historyEmpty), findsOneWidget);
      expect(find.text(en.historyEmptyHint), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byTooltip(en.historyOptions), findsNothing);
      expect(find.byType(RefreshIndicator), findsNothing);
      // The switch is still there to leave it.
      expect(segment(en.librarySectionPodcasts), findsOneWidget);
    });

    testWidgets('search, podcast filter and the ⋯ menu are on the search row', (
      tester,
    ) async {
      await openLibrary(
        tester,
        entries: [
          entry('Alpha', 'a1', DateTime(2026, 5, 10, 9), title: 'Rust tips'),
          entry('Bravo', 'b1', DateTime(2026, 5, 10, 8), title: 'Go news'),
        ],
      );
      expect(find.byIcon(Icons.filter_list), findsOneWidget);
      expect(find.byIcon(Icons.more_horiz), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'rust');
      await settle(tester);
      expect(find.text('Rust tips'), findsOneWidget);
      expect(find.text('Go news'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await settle(tester);

      await tester.tap(find.byTooltip(en.historyFilter));
      await settle(tester);
      await tester.tap(find.text('Bravo').last);
      await settle(tester);
      expect(find.text('Go news'), findsOneWidget);
      expect(find.text('Rust tips'), findsNothing);
    });

    testWidgets('Clear history asks first, then empties it', (tester) async {
      final env = await openLibrary(
        tester,
        entries: [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
      );
      await tester.tap(find.byTooltip(en.historyOptions));
      await settle(tester);
      await tester.tap(find.text(en.historyClear));
      await settle(tester);
      expect(find.text(en.historyClearTitle), findsOneWidget);
      await tester.tap(find.text(en.historyClear).last);
      await settle(tester);
      expect(env.history.current, isEmpty);
      expect(find.text(en.historyEmpty), findsOneWidget);
    });

    testWidgets('a swipe removes one entry with Undo, and Undo keeps it', (
      tester,
    ) async {
      final env = await openLibrary(
        tester,
        entries: [
          entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
          entry('Alpha', 'a2', DateTime(2026, 5, 10, 8)),
        ],
      );
      await tester.drag(find.text('Episode a1'), const Offset(-600, 0));
      await settle(tester);
      expect(find.text('Episode a1'), findsNothing);
      expect(find.text(en.historyUndo), findsOneWidget);
      await tester.tap(find.text(en.historyUndo));
      await settle(tester);
      await snackBarGone(tester);
      expect(find.text('Episode a1'), findsOneWidget);
      expect(env.history.removed, isEmpty);

      await tester.drag(find.text('Episode a2'), const Offset(-600, 0));
      await settle(tester);
      await snackBarGone(tester);
      expect(env.history.removed, [
        (Uri.parse('https://alpha.example.com/f'), 'a2'),
      ]);
    });

    testWidgets('a long press offers Remove from history', (tester) async {
      await openLibrary(
        tester,
        entries: [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
      );
      await tester.longPress(find.byType(ListTile));
      await settle(tester);
      expect(find.text(en.historyRemove), findsOneWidget);
    });

    testWidgets('a tap opens the episode, a file of My files plays', (
      tester,
    ) async {
      final env = await openLibrary(
        tester,
        entries: [
          entry('Alpha', 'a1', DateTime(2026, 5, 10, 9)),
          HistoryEntry(
            feedUrl: localFilesFeedUrl,
            guid: 'f1',
            listenedAt: DateTime(2026, 5, 10, 8).toUtc(),
            episodeTitle: 'Lecture f1',
            podcastTitle: '',
            enclosureUrl: localFilesFeedUrl.replace(path: '/f1'),
          ),
        ],
      );
      await tester.tap(find.text('Lecture f1'));
      await settle(tester);
      expect(env.player.playCalls.single.$2.guid, 'f1');
      await tester.tap(find.text('Episode a1'));
      await settle(tester);
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });

    testWidgets('leaving the Library finishes a pending removal', (
      tester,
    ) async {
      final env = await openLibrary(
        tester,
        entries: [entry('Alpha', 'a1', DateTime(2026, 5, 10, 9))],
      );
      await tester.drag(find.text('Episode a1'), const Offset(-600, 0));
      await settle(tester);
      expect(env.history.removed, isEmpty);
      await tester.tap(segment(en.librarySectionPodcasts));
      await settle(tester);
      expect(env.history.removed, hasLength(1));
    });
  });

  group('large text', () {
    Future<void> check(WidgetTester tester, String locale, double scale) async {
      phone(tester, 320);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // The Library header's date line already overflows by a few dp at this
      // size (screen_header.dart, not part of this change): collect the
      // errors and require that none comes from the switch.
      final errors = <String>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details.toString());
      try {
        await openLibrary(tester, locale: locale);
      } finally {
        FlutterError.onError = previous;
      }
      for (final error in errors) {
        expect(
          error,
          isNot(contains('library_section.dart')),
          reason: 'the switch must not overflow',
        );
      }
      final l = lang(locale);
      final labels = [
        l.librarySectionPodcasts,
        l.librarySectionRadio,
        l.historyTitle,
      ];
      for (final label in labels) {
        expect(segment(label), findsOneWidget, reason: '$locale $label');
        final paragraph = tester.renderObject<RenderParagraph>(segment(label));
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(paragraph.getMinIntrinsicWidth(double.infinity)),
          reason: '$locale "$label" must not be clipped at $scale',
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(
          tester.getTopRight(segment(label)).dx,
          lessThanOrEqualTo(320),
          reason: '$locale "$label" must stay on screen',
        );
      }
    }

    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('at 2.0 on 320 dp the icons go and no label is clipped '
          '($locale)', (tester) async {
        await check(tester, locale, 2);
        for (final icon in [Icons.mic_none, Icons.radio, Icons.history]) {
          expect(
            find.descendant(of: switchKey, matching: find.byIcon(icon)),
            findsNothing,
          );
        }
      });
    }

    testWidgets('when only the labels fit side by side, they stay in a row', (
      tester,
    ) async {
      phone(tester, 450);
      await openLibrary(tester, stored: null);
      for (final icon in [Icons.mic_none, Icons.radio, Icons.history]) {
        expect(
          find.descendant(of: switchKey, matching: find.byIcon(icon)),
          findsNothing,
        );
      }
      final tops = {
        for (final label in [
          en.librarySectionPodcasts,
          en.librarySectionRadio,
          en.historyTitle,
        ])
          tester.getTopLeft(segment(label)).dy,
      };
      expect(tops, hasLength(1));
    });

    testWidgets('the empty Library scrolls when the stacked switch leaves no '
        'room for its empty state', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      addTearDown(tester.view.reset);
      await openLibrary(tester, stored: null, locale: 'es');
      expect(tester.takeException(), isNull);
      expect(find.text(lang('es').homeEmptyLibrary), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('with room, the icons stay', (tester) async {
      phone(tester, 700);
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openLibrary(tester, stored: null);
      for (final icon in [Icons.mic_none, Icons.radio, Icons.history]) {
        expect(
          find.descendant(of: switchKey, matching: find.byIcon(icon)),
          findsOneWidget,
        );
      }
    });
  });
}
