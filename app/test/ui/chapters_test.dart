import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

Duration s(int seconds) => Duration(seconds: seconds);

final podcast = podcastOf(
  'Alpha',
  episodes: [episodeOf('Pilot', duration: const Duration(minutes: 30))],
);
final episode = podcast.episodes.single;

final chapters = [
  Chapter(start: s(0), title: 'Intro'),
  Chapter(start: s(60), title: 'The news'),
  Chapter(start: s(300), title: ''),
  Chapter(start: s(900), title: 'Goodbye'),
];

PlaybackState playingAt(Duration position, [List<Chapter>? list]) =>
    PlaybackState(
      podcast: podcast,
      episode: episode,
      playing: true,
      position: position,
      duration: episode.duration,
      chapters: list ?? chapters,
    );

/// Opens the full player on [state].
Future<FakeEpisodePlayer> openPlayer(
  WidgetTester tester,
  PlaybackState state, {
  String locale = 'en',
}) async {
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    player: player,
    locale: locale,
  );
  await tester.tap(find.widgetWithText(ListTile, 'Alpha'));
  await tester.pumpAndSettle();
  player.emit(state);
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  return player;
}

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

final l10n = l10nOf('en');

Finder chapterButton(String title) => find.descendant(
  of: find.byTooltip(l10n.playerChapters),
  matching: find.text(title),
);

void main() {
  group('in the player', () {
    testWidgets('an episode without chapters shows no chapter controls', (
      tester,
    ) async {
      await openPlayer(tester, playingAt(s(10), const []));
      expect(find.byTooltip(l10n.playerPreviousChapter), findsNothing);
      expect(find.byTooltip(l10n.playerNextChapter), findsNothing);
      expect(find.byTooltip(l10n.playerChapters), findsNothing);
      // The rest of the player is as it was.
      expect(find.byTooltip(l10n.playerRestartEpisode), findsOneWidget);
      expect(find.byTooltip(l10n.playerNextEpisode), findsOneWidget);
    });

    testWidgets('shows the current chapter and follows the position', (
      tester,
    ) async {
      final player = await openPlayer(tester, playingAt(s(10)));
      expect(chapterButton('Intro'), findsOneWidget);
      player.emit(playingAt(s(100)));
      await tester.pumpAndSettle();
      expect(chapterButton('The news'), findsOneWidget);
      expect(chapterButton('Intro'), findsNothing);
    });

    testWidgets('a chapter without a title is numbered', (tester) async {
      await openPlayer(tester, playingAt(s(400)));
      expect(chapterButton('Chapter 3'), findsOneWidget);
    });

    testWidgets('next chapter seeks to the start of the next one', (
      tester,
    ) async {
      final player = await openPlayer(tester, playingAt(s(100)));
      await tester.tap(find.byTooltip(l10n.playerNextChapter));
      await tester.pump();
      expect(player.seekCalls, [s(300)]);
    });

    testWidgets('next chapter is disabled in the last chapter', (tester) async {
      final player = await openPlayer(tester, playingAt(s(1000)));
      final button = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.keyboard_double_arrow_right),
      );
      expect(button.onPressed, isNull);
      await tester.tap(find.byTooltip(l10n.playerNextChapter));
      expect(player.seekCalls, isEmpty);
    });

    testWidgets('previous chapter goes back to the start of the chapter', (
      tester,
    ) async {
      final player = await openPlayer(tester, playingAt(s(100)));
      await tester.tap(find.byTooltip(l10n.playerPreviousChapter));
      await tester.pump();
      expect(player.seekCalls, [s(60)]);
    });

    testWidgets('previous chapter within 3 seconds of a start goes to the '
        'previous chapter', (tester) async {
      final player = await openPlayer(tester, playingAt(s(62)));
      await tester.tap(find.byTooltip(l10n.playerPreviousChapter));
      await tester.pump();
      expect(player.seekCalls, [s(0)]);
    });

    testWidgets('the restart-episode and skip buttons still do their job', (
      tester,
    ) async {
      final player = await openPlayer(tester, playingAt(s(100)));
      await tester.tap(find.byTooltip(l10n.playerRestartEpisode));
      await tester.pump();
      expect(player.seekCalls, [Duration.zero]);
    });
  });

  group('the chapter list', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byTooltip(l10n.playerChapters));
      await tester.pumpAndSettle();
    }

    testWidgets('lists every chapter with its start, the current marked', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await openPlayer(tester, playingAt(s(100)));
      await openSheet(tester);
      final sheet = find.byType(BottomSheet);
      for (final text in [
        'Intro',
        'The news',
        'Chapter 3',
        'Goodbye',
        '0:00',
        '1:00',
        '5:00',
        '15:00',
      ]) {
        expect(
          find.descendant(of: sheet, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      // Only the current chapter has the mark.
      expect(find.bySemanticsLabel(l10n.chapterNowPlaying), findsOneWidget);
      final current = find.ancestor(
        of: find.descendant(of: sheet, matching: find.text('The news')),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: current, matching: find.byIcon(Icons.equalizer)),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('tapping a chapter seeks to it and closes the list', (
      tester,
    ) async {
      final player = await openPlayer(tester, playingAt(s(100)));
      await openSheet(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Goodbye'),
        ),
      );
      await tester.pumpAndSettle();
      expect(player.seekCalls, [s(900)]);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('the mark moves while the list is open', (tester) async {
      final semantics = tester.ensureSemantics();
      final player = await openPlayer(tester, playingAt(s(10)));
      await openSheet(tester);
      Finder markedTitle(String title) => find.descendant(
        of: find.ancestor(
          of: find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text(title),
          ),
          matching: find.byType(ListTile),
        ),
        matching: find.byIcon(Icons.equalizer),
      );
      expect(markedTitle('Intro'), findsOneWidget);
      player.emit(playingAt(s(950)));
      await tester.pumpAndSettle();
      expect(markedTitle('Intro'), findsNothing);
      expect(markedTitle('Goodbye'), findsOneWidget);
      semantics.dispose();
    });
  });

  for (final locale in ['en', 'es', 'ca']) {
    group('$locale: 320 points wide', () {
      final texts = l10nOf(locale);
      final long = [
        Chapter(
          start: s(0),
          title: 'A really quite long chapter title that goes on and on',
        ),
        Chapter(start: s(3700), title: ''),
      ];

      testWidgets('the player with chapters fits', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await openPlayer(tester, playingAt(s(10), long), locale: locale);
        expect(tester.takeException(), isNull);
        expect(find.byTooltip(texts.playerNextChapter), findsOneWidget);
        expect(find.byTooltip(texts.playerPreviousChapter), findsOneWidget);
        expect(find.byTooltip(texts.playerChapters), findsOneWidget);
        // Playing, skipping and the episode buttons are all still there.
        expect(find.byTooltip(texts.playerRestartEpisode), findsOneWidget);
        expect(find.byTooltip(texts.playerNextEpisode), findsOneWidget);
      });

      testWidgets('the chapter list fits', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await openPlayer(tester, playingAt(s(4000), long), locale: locale);
        await tester.tap(find.byTooltip(texts.playerChapters));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(texts.chapterNumber(2)), findsWidgets);
        // 3700 s is over an hour: the start shows hours.
        expect(find.text('1:01:40'), findsOneWidget);
      });
    });
  }
}
