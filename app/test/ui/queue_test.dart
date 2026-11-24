import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final alpha = podcastOf(
  'Alpha',
  author: 'Ann',
  episodes: [
    episodeOf('Now', duration: const Duration(minutes: 30)),
    episodeOf('Q1', duration: const Duration(minutes: 5, seconds: 9)),
    episodeOf('Q2', duration: const Duration(hours: 1, minutes: 2, seconds: 3)),
    episodeOf('Q3'),
    episodeOf('Free'),
  ],
);
final bravo = podcastOf(
  'Bravo',
  episodes: [episodeOf('B1', duration: const Duration(minutes: 20))],
);

Episode ep(String guid) => alpha.episodes.firstWhere(
  (e) => e.guid == guid,
  orElse: () => bravo.episodes.single,
);

class Setup {
  Setup(this.player, this.queue, this.states);
  final FakeEpisodePlayer player;
  final FakeQueueRepository queue;
  final FakeEpisodeStateRepository states;
}

/// Opens the library of two podcasts, with [queued] in the queue and, if
/// [playing], "Now" playing.
Future<Setup> openLibrary(
  WidgetTester tester, {
  List<(Podcast, Episode)>? queued,
  bool playing = false,
  String locale = 'en',
}) async {
  final player = FakeEpisodePlayer();
  final queue = FakeQueueRepository(
    queued ?? [(alpha, ep('Q1')), (alpha, ep('Q2')), (bravo, ep('B1'))],
  );
  final states = FakeEpisodeStateRepository();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha, bravo]),
    player: player,
    queue: queue,
    episodeStates: states,
    locale: locale,
  );
  if (playing) {
    player.emit(
      PlaybackState(
        podcast: alpha,
        episode: ep('Now'),
        playing: true,
        duration: ep('Now').duration,
      ),
    );
    await tester.pumpAndSettle();
  }
  return Setup(player, queue, states);
}

Future<void> openAlpha(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ListTile, 'Alpha'));
  await tester.pumpAndSettle();
}

Future<void> openQueueFromMini(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.byTooltip(l10n.queueOpen),
    ),
  );
  await tester.pumpAndSettle();
}

/// The icon with the accessibility [label] (no semantics tree needed).
Finder iconLabeled(String label) => find.byWidgetPredicate(
  (widget) => widget is Icon && widget.semanticLabel == label,
);

Finder row(String title) => find.widgetWithText(ListTile, title);

List<String> queueTitles(WidgetTester tester) => tester
    .widgetList<ListTile>(
      find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(ListTile),
      ),
    )
    .map((t) => (t.title! as Text).data!)
    .toList();

void main() {
  group('episode menu (podcast screen)', () {
    testWidgets('every episode has a ⋮ menu with Play next and Add to end', (
      tester,
    ) async {
      await openLibrary(tester, queued: const []);
      await openAlpha(tester);
      expect(find.byTooltip(l10n.episodeOptions), findsNWidgets(5));
      await tester.tap(find.byTooltip(l10n.episodeOptions).first);
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsOneWidget);
      expect(find.text(l10n.episodeMenuAddLast), findsOneWidget);
    });

    testWidgets('long press opens the same menu', (tester) async {
      await openLibrary(tester, queued: const []);
      await openAlpha(tester);
      await tester.longPress(row('Q3'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsOneWidget);
      expect(find.text(l10n.episodeMenuAddLast), findsOneWidget);
    });

    testWidgets('Play next puts the episode first and confirms', (
      tester,
    ) async {
      final s = await openLibrary(tester);
      await openAlpha(tester);
      await tester.longPress(row('Q3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuPlayNext));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), [
        'Q3',
        'Q1',
        'Q2',
        'B1',
      ]);
      expect(s.queue.current.first.podcast.title, 'Alpha');
      expect(find.text(l10n.queueAddedNext), findsOneWidget);
      expect(s.player.playCalls, isEmpty);
    });

    testWidgets('Add to end puts the episode last and confirms', (
      tester,
    ) async {
      final s = await openLibrary(tester);
      await openAlpha(tester);
      await tester.tap(
        find.descendant(
          of: row('Free'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuAddLast));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), [
        'Q1',
        'Q2',
        'B1',
        'Free',
      ]);
      expect(find.text(l10n.queueAddedLast), findsOneWidget);
    });

    testWidgets('an already queued episode moves to the new position', (
      tester,
    ) async {
      final s = await openLibrary(tester);
      await openAlpha(tester);
      await tester.longPress(row('Q2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuPlayNext));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q2', 'Q1', 'B1']);
      await tester.longPress(row('Q2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuAddLast));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'B1', 'Q2']);
    });

    testWidgets('the episode that plays cannot be queued from the menu', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true, queued: const []);
      await openAlpha(tester);
      // "Now" is the playing episode: no menu button, no long-press menu.
      expect(
        find.descendant(
          of: row('Now'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
        findsNothing,
      );
      await tester.longPress(row('Now'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsNothing);
      expect(find.text(l10n.episodeMenuAddLast), findsNothing);
      expect(s.queue.current, isEmpty);
      // Every other episode still has it.
      expect(find.byTooltip(l10n.episodeOptions), findsNWidgets(4));
    });

    testWidgets('the menu returns when another episode plays', (tester) async {
      final s = await openLibrary(tester, playing: true, queued: const []);
      await openAlpha(tester);
      s.player.emit(
        PlaybackState(podcast: alpha, episode: ep('Free'), playing: true),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: row('Now'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row('Free'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
        findsNothing,
      );
    });

    testWidgets('only queued episodes of this podcast show the marker', (
      tester,
    ) async {
      await openLibrary(tester);
      await openAlpha(tester);
      for (final title in ['Q1', 'Q2']) {
        expect(
          find.descendant(
            of: row(title),
            matching: iconLabeled(l10n.episodeQueued),
          ),
          findsOneWidget,
          reason: title,
        );
      }
      for (final title in ['Now', 'Q3', 'Free']) {
        expect(
          find.descendant(
            of: row(title),
            matching: iconLabeled(l10n.episodeQueued),
          ),
          findsNothing,
          reason: title,
        );
      }
    });

    testWidgets('the marker follows the queue', (tester) async {
      final s = await openLibrary(tester, queued: const []);
      await openAlpha(tester);
      expect(iconLabeled(l10n.episodeQueued), findsNothing);
      await s.queue.addLast(alpha, ep('Q3'));
      await tester.pumpAndSettle();
      expect(iconLabeled(l10n.episodeQueued), findsOneWidget);
      await s.queue.clear();
      await tester.pumpAndSettle();
      expect(iconLabeled(l10n.episodeQueued), findsNothing);
    });

    testWidgets('tapping a queued episode plays it and removes it', (
      tester,
    ) async {
      final s = await openLibrary(tester);
      await openAlpha(tester);
      await tester.tap(find.text('Q2'));
      await tester.pumpAndSettle();
      expect(s.player.playCalls.single.$2.guid, 'Q2');
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'B1']);
    });

    testWidgets('tapping another episode does not queue the interrupted one', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true);
      await openAlpha(tester);
      // The "Show archived" chip pushes the last row under the mini player.
      await tester.ensureVisible(find.text('Free'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Free'));
      await tester.pumpAndSettle();
      expect(s.player.playCalls.single.$2.guid, 'Free');
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'Q2', 'B1']);
    });
  });

  group('queue screen', () {
    testWidgets('opens from the mini player', (tester) async {
      await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      expect(find.byType(QueueScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, l10n.queueTitle), findsOneWidget);
    });

    testWidgets('opens from the player screen', (tester) async {
      await openLibrary(tester, playing: true);
      await tester.tap(find.byType(MiniPlayer).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.queueOpen));
      await tester.pumpAndSettle();
      expect(find.byType(QueueScreen), findsOneWidget);
    });

    testWidgets('shows Now playing and the queued rows in order', (
      tester,
    ) async {
      await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      expect(find.text(l10n.playerNowPlaying), findsOneWidget);
      expect(row('Now'), findsOneWidget);
      expect(
        find.descendant(of: row('Now'), matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(find.text(l10n.queueUpNext(3)), findsOneWidget);
      expect(queueTitles(tester), ['Q1', 'Q2', 'B1']);
      expect(
        find.descendant(of: row('Q1'), matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('B1'), matching: find.text('Bravo')),
        findsOneWidget,
      );
    });

    testWidgets('rows show the duration, or the time left once started', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true);
      s.states.seed(
        alpha.feedUrl,
        'Q1',
        const EpisodeState(position: Duration(minutes: 2)),
      );
      await openQueueFromMini(tester);
      expect(
        find.descendant(
          of: row('Q1'),
          matching: find.text(l10n.episodeRemaining(4)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('Q2'), matching: find.text('1:02:03')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('B1'), matching: find.text('20:00')),
        findsOneWidget,
      );
    });

    testWidgets('an episode without duration shows no time', (tester) async {
      await openLibrary(tester, playing: true, queued: [(alpha, ep('Q3'))]);
      await openQueueFromMini(tester);
      expect(row('Q3'), findsOneWidget);
      expect(queueTitles(tester), ['Q3']);
    });

    testWidgets('empty queue shows the empty state, still with Now playing', (
      tester,
    ) async {
      await openLibrary(tester, playing: true, queued: const []);
      await openQueueFromMini(tester);
      expect(find.text(l10n.queueEmpty), findsOneWidget);
      expect(find.text(l10n.queueEmptyHint), findsOneWidget);
      expect(row('Now'), findsOneWidget);
      expect(find.byType(ReorderableListView), findsNothing);
      final clear = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.clear_all),
      );
      expect(clear.onPressed, isNull);
    });

    testWidgets('follows changes of the queue and of what plays', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await s.queue.takeFirst();
      await tester.pumpAndSettle();
      expect(queueTitles(tester), ['Q2', 'B1']);
      expect(find.text(l10n.queueUpNext(2)), findsOneWidget);
      await s.queue.addLast(alpha, ep('Q3'));
      await tester.pumpAndSettle();
      expect(queueTitles(tester), ['Q2', 'B1', 'Q3']);
      await s.queue.clear();
      await tester.pumpAndSettle();
      expect(find.text(l10n.queueEmpty), findsOneWidget);
    });

    testWidgets('tapping a row plays it now and removes it', (tester) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.tap(find.text('Q2'));
      await tester.pumpAndSettle();
      expect(s.player.playCalls.single.$2.guid, 'Q2');
      expect(queueTitles(tester), ['Q1', 'B1']);
    });

    testWidgets('dragging the handle reorders and saves the order', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      final handles = iconLabeled(l10n.queueReorder);
      expect(handles, findsNWidgets(3));
      await tester.drag(handles.first, const Offset(0, 130));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q2', 'B1', 'Q1']);
      expect(queueTitles(tester), ['Q2', 'B1', 'Q1']);
      expect(s.queue.writes, ['move']);
    });

    testWidgets('swiping a row removes it with an undo snackbar', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.drag(row('Q2'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'B1']);
      expect(queueTitles(tester), ['Q1', 'B1']);
      expect(find.text(l10n.queueRemoved('Q2')), findsOneWidget);
      expect(find.text(l10n.queueUndo), findsOneWidget);
    });

    testWidgets('undo puts the episode back where it was', (tester) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.drag(row('Q2'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.queueUndo));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'Q2', 'B1']);
      expect(queueTitles(tester), ['Q1', 'Q2', 'B1']);
    });

    testWidgets('undo of the first and of the last row', (tester) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.drag(row('Q1'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.queueUndo));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'Q2', 'B1']);

      await tester.drag(row('B1'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.queueUndo));
      await tester.pumpAndSettle();
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'Q2', 'B1']);
    });

    testWidgets('Clear queue asks first; cancel keeps the queue', (
      tester,
    ) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.tap(find.byTooltip(l10n.queueClear));
      await tester.pumpAndSettle();
      expect(find.text(l10n.queueClearConfirmTitle), findsOneWidget);
      expect(find.text(l10n.queueClearConfirmBody(3)), findsOneWidget);
      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();
      expect(s.queue.current, hasLength(3));
      expect(queueTitles(tester), ['Q1', 'Q2', 'B1']);
    });

    testWidgets('confirming Clear empties the queue', (tester) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.tap(find.byTooltip(l10n.queueClear));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.queueClearConfirm));
      await tester.pumpAndSettle();
      expect(s.queue.current, isEmpty);
      expect(find.text(l10n.queueEmpty), findsOneWidget);
      expect(row('Now'), findsOneWidget);
    });

    testWidgets('nothing playing: the queue still shows, no Now playing', (
      tester,
    ) async {
      final s = await openLibrary(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const QueueScreen()),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.playerNowPlaying), findsNothing);
      expect(queueTitles(tester), ['Q1', 'Q2', 'B1']);
      expect(s.queue.current, hasLength(3));
    });
  });

  group('localization', () {
    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: menu, queue screen and empty state', (
        tester,
      ) async {
        final t = lookupAppLocalizations(Locale(locale));
        final s = await openLibrary(tester, playing: true, locale: locale);
        await openAlpha(tester);
        await tester.longPress(row('Q3'));
        await tester.pumpAndSettle();
        expect(find.text(t.episodeMenuPlayNext), findsOneWidget);
        expect(find.text(t.episodeMenuAddLast), findsOneWidget);
        await tester.tap(find.text(t.episodeMenuAddLast));
        await tester.pumpAndSettle();
        expect(find.text(t.queueAddedLast), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byTooltip(t.queueOpen),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(t.queueUpNext(4)), findsOneWidget);
        await s.queue.clear();
        await tester.pumpAndSettle();
        expect(find.text(t.queueEmpty), findsOneWidget);
        expect(find.text(t.queueEmptyHint), findsOneWidget);
      });
    }

    test('plural forms', () {
      for (final code in ['en', 'es', 'ca']) {
        final t = lookupAppLocalizations(Locale(code));
        expect(t.queueUpNext(1), isNot(contains('1 1')));
        expect(t.queueUpNext(1), contains('1'));
        expect(t.queueUpNext(2), contains('2'));
        expect(t.queueUpNext(1), isNot(t.queueUpNext(2)));
        expect(t.queueClearConfirmBody(1), isNot(t.queueClearConfirmBody(2)));
      }
    });
  });

  group('player screen', () {
    Future<Setup> openPlayer(
      WidgetTester tester, {
      List<(Podcast, Episode)>? queued,
      String locale = 'en',
    }) async {
      final s = await openLibrary(
        tester,
        playing: true,
        queued: queued,
        locale: locale,
      );
      await tester.tap(find.byType(MiniPlayer).first);
      await tester.pumpAndSettle();
      return s;
    }

    testWidgets('Next episode is disabled while the queue is empty', (
      tester,
    ) async {
      await openPlayer(tester, queued: const []);
      final next = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.skip_next),
      );
      expect(next.onPressed, isNull);
      expect(find.byTooltip(l10n.playerNextEpisode), findsOneWidget);
    });

    testWidgets(
      'Restart episode seeks to the start, even with an empty queue',
      (tester) async {
        final s = await openPlayer(tester, queued: const []);
        await tester.tap(find.byTooltip(l10n.playerRestartEpisode));
        await tester.pumpAndSettle();
        expect(s.player.seekCalls.last, Duration.zero);
      },
    );

    testWidgets('transport row is symmetric around play/pause', (tester) async {
      await openPlayer(tester);
      final restart = tester.getCenter(
        find.byTooltip(l10n.playerRestartEpisode),
      );
      final next = tester.getCenter(find.byTooltip(l10n.playerNextEpisode));
      final play = tester.getCenter(find.byType(PlayPauseButton).last);
      expect(restart.dy, next.dy);
      expect(play.dx - restart.dx, closeTo(next.dx - play.dx, 0.5));
    });

    testWidgets('transport row fits a 320-point-wide screen', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await openPlayer(tester);
      expect(tester.takeException(), isNull);
      expect(find.byTooltip(l10n.playerRestartEpisode), findsOneWidget);
      expect(find.byTooltip(l10n.playerNextEpisode), findsOneWidget);
    });

    testWidgets('Next episode plays the first queued one and removes it', (
      tester,
    ) async {
      final s = await openPlayer(tester);
      final next = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.skip_next),
      );
      expect(next.onPressed, isNotNull);
      await tester.tap(find.byTooltip(l10n.playerNextEpisode));
      await tester.pumpAndSettle();
      expect(s.player.playCalls.single.$2.guid, 'Q1');
      expect(s.queue.current.map((e) => e.episode.guid), ['Q2', 'B1']);
    });

    testWidgets('it enables and disables with the queue', (tester) async {
      final s = await openPlayer(tester, queued: const []);
      await s.queue.addLast(alpha, ep('Q3'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.skip_next),
            )
            .onPressed,
        isNotNull,
      );
      await s.queue.clear();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.skip_next),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('the back and forward seconds buttons are still there', (
      tester,
    ) async {
      await openPlayer(tester);
      expect(find.byTooltip(l10n.playerBack(15)), findsOneWidget);
      expect(find.byTooltip(l10n.playerForward(30)), findsOneWidget);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: Next episode tooltip', (tester) async {
        final t = lookupAppLocalizations(Locale(locale));
        await openPlayer(tester, locale: locale);
        expect(find.byTooltip(t.playerNextEpisode), findsOneWidget);
        expect(find.byTooltip(t.queueOpen), findsOneWidget);
      });
    }
  });
}
