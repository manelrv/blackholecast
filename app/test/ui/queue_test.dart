import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart'
    show previousRestartThreshold;
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/podcast/episode_row.dart' show PlayControl;
import 'package:blackholecast/ui/queue/queue_now_playing.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_playback_settings_repository.dart';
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

final charlie = podcastOf(
  'Charlie',
  episodes: [
    episodeOf('Charlie - Big news', duration: const Duration(minutes: 30)),
    episodeOf('Charlie', duration: const Duration(minutes: 10)),
  ],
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
  List<Podcast>? podcasts,
  PlaybackSettings? settings,
  List<Override> overrides = const [],
}) async {
  final player = FakeEpisodePlayer();
  final queue = FakeQueueRepository(
    queued ?? [(alpha, ep('Q1')), (alpha, ep('Q2')), (bravo, ep('B1'))],
  );
  final states = FakeEpisodeStateRepository();
  await pumpApp(
    tester,
    FakePodcastRepository(podcasts ?? [alpha, bravo]),
    player: player,
    queue: queue,
    episodeStates: states,
    settings: settings == null
        ? null
        : FakePlaybackSettingsRepository(settings),
    locale: locale,
    overrides: overrides,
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

/// The vertical scrollable of the podcast screen's episode list.
final _listScrollable = find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;

Future<void> openAlpha(WidgetTester tester) async {
  await tester.tap(libraryPodcast('Alpha'));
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

/// The "Now playing" card of the queue screen.
Finder get nowCard => find.byType(QueueNowPlaying);

/// The queue screen's meta line ("4 episodes · 1 h 27 min").
Finder get metaLine => find.byKey(const ValueKey('queue-meta'));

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
    testWidgets('rows have no ⋯ button; a long press opens the menu with '
        'Play next and Add to end', (tester) async {
      await openLibrary(tester, queued: const []);
      await openAlpha(tester);
      expect(find.byTooltip(l10n.episodeOptions), findsNothing);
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
      // The shared search field is taller; scroll the row into view.
      await tester.ensureVisible(row('Free'));
      await tester.pumpAndSettle();
      await tester.longPress(row('Free'));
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
      // "Now" is the playing episode: its long-press menu has no queue
      // entries (the other entries stay).
      await tester.longPress(row('Now'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsNothing);
      expect(find.text(l10n.episodeMenuAddLast), findsNothing);
      expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
      expect(s.queue.current, isEmpty);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      // Every other episode still has them.
      await tester.scrollUntilVisible(
        row('Free'),
        100,
        scrollable: _listScrollable,
      );
      await tester.pumpAndSettle();
      await tester.longPress(row('Free'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsOneWidget);
      expect(find.text(l10n.episodeMenuAddLast), findsOneWidget);
    });

    testWidgets('the menu returns when another episode plays', (tester) async {
      final s = await openLibrary(tester, playing: true, queued: const []);
      await openAlpha(tester);
      s.player.emit(
        PlaybackState(podcast: alpha, episode: ep('Free'), playing: true),
      );
      await tester.pumpAndSettle();
      await tester.longPress(row('Now'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        row('Free'),
        100,
        scrollable: _listScrollable,
      );
      await tester.longPress(row('Free'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsNothing);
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
      await tester.tap(find.byKey(const ValueKey('play-Q2')));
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
      await tester.scrollUntilVisible(
        row('Free'),
        100,
        scrollable: _listScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('play-Free')));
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
      expect(
        find.descendant(
          of: find.byType(QueueScreen),
          matching: find.text(l10n.queueTitle),
        ),
        findsOneWidget,
      );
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
      expect(
        find.descendant(of: nowCard, matching: find.text('Now')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: nowCard, matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(find.text(l10n.queueSummary(3, '1 h 27 min')), findsOneWidget);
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
          matching: find.text(l10n.episodeTimeLeft('3 min')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('Q2'), matching: find.text('1 h 2 min')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('B1'), matching: find.text('20 min')),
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
      expect(
        find.descendant(of: nowCard, matching: find.text('Now')),
        findsOneWidget,
      );
      expect(find.byType(ReorderableListView), findsNothing);
      expect(metaLine, findsNothing);
      final clear = tester.widget<TextButton>(
        find.byKey(const ValueKey('queue-clear')),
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
      expect(find.text(l10n.queueSummary(2, '1 h 22 min')), findsOneWidget);
      await s.queue.addLast(alpha, ep('Q3'));
      await tester.pumpAndSettle();
      expect(queueTitles(tester), ['Q2', 'B1', 'Q3']);
      await s.queue.clear();
      await tester.pumpAndSettle();
      expect(find.text(l10n.queueEmpty), findsOneWidget);
    });

    testWidgets('tapping a row opens its detail; Play plays it now and removes '
        'it', (tester) async {
      final s = await openLibrary(tester, playing: true);
      await openQueueFromMini(tester);
      await tester.tap(find.text('Q2'));
      await tester.pumpAndSettle();
      expect(s.player.playCalls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('episode-detail-play')));
      await tester.pumpAndSettle();
      expect(s.player.playCalls.single.$2.guid, 'Q2');
      expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'B1']);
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
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.queueClearConfirm),
        ),
      );
      await tester.pumpAndSettle();
      expect(s.queue.current, isEmpty);
      expect(find.text(l10n.queueEmpty), findsOneWidget);
      expect(
        find.descendant(of: nowCard, matching: find.text('Now')),
        findsOneWidget,
      );
    });

    testWidgets('nothing playing: the queue still shows, no Now playing', (
      tester,
    ) async {
      final s = await openLibrary(tester);
      await openTab(tester, ShellTab.upNext);
      expect(find.text(l10n.playerNowPlaying), findsNothing);
      expect(queueTitles(tester), ['Q1', 'Q2', 'B1']);
      expect(s.queue.current, hasLength(3));
    });
  });

  group('up next screen (S6)', () {
    Finder inScreen(Finder f) =>
        find.descendant(of: find.byType(QueueScreen), matching: f);

    group('meta line', () {
      testWidgets('count and total time left of known lengths', (tester) async {
        await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        // 5:09 + 1:02:03 + 20:00 = 1 h 27 min 12 s, rounded down.
        expect(tester.widget<Text>(metaLine).data, '3 episodes · 1 h 27 min');
      });

      testWidgets('uses the time left of started episodes', (tester) async {
        final s = await openLibrary(tester, playing: true);
        s.states.seed(
          alpha.feedUrl,
          'Q1',
          const EpisodeState(position: Duration(minutes: 2)),
        );
        await openQueueFromMini(tester);
        // 3:09 + 1:02:03 + 20:00 = 1 h 25 min 12 s.
        expect(tester.widget<Text>(metaLine).data, '3 episodes · 1 h 25 min');
      });

      testWidgets('a + marks unknown lengths, which add nothing', (
        tester,
      ) async {
        await openLibrary(
          tester,
          playing: true,
          queued: [(alpha, ep('Q1')), (alpha, ep('Q3'))],
        );
        await openQueueFromMini(tester);
        expect(tester.widget<Text>(metaLine).data, '2 episodes · 5 min+');
      });

      testWidgets('only unknown lengths: just the count', (tester) async {
        await openLibrary(tester, playing: true, queued: [(alpha, ep('Q3'))]);
        await openQueueFromMini(tester);
        expect(tester.widget<Text>(metaLine).data, '1 episode');
      });

      testWidgets('follows the queue', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        await s.queue.addLast(alpha, ep('Q3'));
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(metaLine).data, '4 episodes · 1 h 27 min+');
      });

      for (final (locale, one, many) in [
        ('en', '1 episode · 5 min', '2 episodes · 1 h 7 min'),
        ('es', '1 episodio · 5 min', '2 episodios · 1 h 7 min'),
        ('ca', '1 episodi · 5 min', '2 episodis · 1 h 7 min'),
      ]) {
        testWidgets('$locale: plural forms', (tester) async {
          final s = await openLibrary(
            tester,
            playing: true,
            queued: [(alpha, ep('Q1'))],
            locale: locale,
          );
          await tester.tap(
            find.descendant(
              of: find.byType(MiniPlayer),
              matching: find.byTooltip(
                lookupAppLocalizations(Locale(locale)).queueOpen,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(metaLine).data, one);
          await s.queue.addLast(alpha, ep('Q2'));
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(metaLine).data, many);
        });
      }
    });

    group('now playing card', () {
      testWidgets('only when something is loaded', (tester) async {
        final s = await openLibrary(tester);
        await openTab(tester, ShellTab.upNext);
        expect(nowCard, findsNothing);
        s.player.emit(
          PlaybackState(
            podcast: alpha,
            episode: ep('Now'),
            playing: true,
            position: const Duration(minutes: 10),
            duration: ep('Now').duration,
          ),
        );
        await tester.pumpAndSettle();
        expect(nowCard, findsOneWidget);
        expect(
          find.descendant(of: nowCard, matching: find.text('Now')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: nowCard, matching: find.text('Alpha')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: nowCard, matching: find.text('20 min left')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: nowCard,
            matching: find.byType(LinearProgressIndicator),
          ),
          findsOneWidget,
        );
      });

      testWidgets('its play/pause is the only amber control', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        final toggle = find.byKey(const ValueKey('queue-now-playing-toggle'));
        expect(toggle, findsOneWidget);
        final amber = Theme.of(tester.element(toggle)).colorScheme.primary;
        final button = tester.widget<IconButton>(toggle);
        expect(button.style?.backgroundColor?.resolve({}), isNull);
        expect(
          find.descendant(of: toggle, matching: find.byIcon(Icons.pause)),
          findsOneWidget,
        );
        // No other filled or play control on the screen: rows have none.
        expect(inScreen(find.byType(FilledButton)), findsNothing);
        expect(inScreen(find.byType(PlayControl)), findsNothing);
        expect(
          inScreen(find.byType(IconButton)),
          findsNWidgets(2), // the toggle and the back button
        );
        // The toggle is painted in the accent colour.
        final material = tester.widget<Material>(
          find.descendant(of: toggle, matching: find.byType(Material)).first,
        );
        expect(material.color, amber);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(s.player.pauseCalls, 1);
        expect(inScreen(find.byIcon(Icons.play_arrow)), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(s.player.resumeCalls, 1);
      });
    });

    group('rows', () {
      testWidgets('anatomy: thumbnail, stripped title, podcast, meta', (
        tester,
      ) async {
        await openLibrary(
          tester,
          playing: true,
          podcasts: [alpha, bravo, charlie],
          queued: [
            (charlie, charlie.episodes[0]),
            (charlie, charlie.episodes[1]),
          ],
        );
        await openQueueFromMini(tester);
        // The repeated podcast name is dropped; a title equal to it stays.
        final stripped = row('Big news');
        expect(stripped, findsOneWidget);
        expect(find.text('Charlie - Big news'), findsNothing);
        expect(
          find.descendant(of: stripped, matching: find.byType(CoverImage)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: stripped, matching: find.text('Charlie')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: stripped, matching: find.text('30 min')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) =>
                  w is ListTile &&
                  w.title is Text &&
                  (w.title! as Text).data == 'Charlie',
            ),
            matching: find.text('10 min'),
          ),
          findsOneWidget,
        );
      });

      testWidgets('a progress bar only for started episodes', (tester) async {
        final s = await openLibrary(tester, playing: true);
        s.states.seed(
          alpha.feedUrl,
          'Q1',
          const EpisodeState(position: Duration(minutes: 2)),
        );
        await openQueueFromMini(tester);
        Finder bar(String t) => find.descendant(
          of: row(t),
          matching: find.byType(LinearProgressIndicator),
        );
        expect(bar('Q1'), findsOneWidget);
        expect(bar('Q2'), findsNothing);
        expect(bar('B1'), findsNothing);
      });

      testWidgets('rows have no play button', (tester) async {
        await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        expect(
          find.descendant(
            of: find.byType(ReorderableListView),
            matching: find.byType(PlayControl),
          ),
          findsNothing,
        );
      });
    });

    group('long-press menu', () {
      Future<void> openMenu(WidgetTester tester, String title) async {
        await tester.longPress(row(title));
        await tester.pumpAndSettle();
      }

      testWidgets('has the five actions', (tester) async {
        await openLibrary(
          tester,
          playing: true,
          overrides: [
            platformServicesProvider.overrideWithValue(
              platformServicesFor(TargetPlatform.fuchsia),
            ),
          ],
        );
        await openQueueFromMini(tester);
        await openMenu(tester, 'Q2');
        for (final label in [
          l10n.episodeMenuPlayNext,
          l10n.queueMenuMoveToEnd,
          l10n.queueMenuRemove,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuArchive,
        ]) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        // Move to end moves an existing entry; Add to end adds a new one, so
        // the queue row never offers it. Remove says Up Next, like the detail.
        expect(find.text('Move to end'), findsOneWidget);
        expect(find.text('Add to end'), findsNothing);
        expect(find.text('Remove from Up Next'), findsOneWidget);
        // No on-device transcription on this platform: no entry.
        expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
      });

      testWidgets('holds Download and Details after its own items', (
        tester,
      ) async {
        await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        await openMenu(tester, 'Q2');
        expect(find.text(l10n.episodeDownload), findsOneWidget);
        expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
        // Own items first.
        expect(
          tester.getTopLeft(find.text(l10n.queueMenuMoveToEnd)).dy,
          lessThan(tester.getTopLeft(find.text(l10n.episodeDownload)).dy),
        );
      });

      testWidgets('a right-click opens the same menu, at the pointer', (
        tester,
      ) async {
        await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        final at = tester.getTopLeft(row('Q2')) + const Offset(150, 20);
        await tester.tapAt(at, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        for (final label in [
          l10n.episodeMenuPlayNext,
          l10n.queueMenuMoveToEnd,
          l10n.queueMenuRemove,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuArchive,
        ]) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        expect(
          tester
              .getTopLeft(
                find.byWidgetPredicate((w) => w is PopupMenuItem).first,
              )
              .dx,
          closeTo(at.dx, 1),
        );
      });

      testWidgets('on-device transcription: Transcribe is listed', (
        tester,
      ) async {
        await openLibrary(
          tester,
          playing: true,
          overrides: [
            platformServicesProvider.overrideWithValue(
              platformServicesFor(TargetPlatform.iOS),
            ),
          ],
        );
        await openQueueFromMini(tester);
        await openMenu(tester, 'Q2');
        expect(find.text(l10n.transcribeEpisodeAction), findsOneWidget);
        expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
      });

      testWidgets('Play next moves the episode to the front', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        await openMenu(tester, 'B1');
        await tester.tap(find.text(l10n.episodeMenuPlayNext));
        await tester.pumpAndSettle();
        expect(s.queue.current.map((e) => e.episode.guid), ['B1', 'Q1', 'Q2']);
        expect(queueTitles(tester), ['B1', 'Q1', 'Q2']);
        expect(s.player.playCalls, isEmpty);
      });

      testWidgets('Move to end puts it last', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        await openMenu(tester, 'Q1');
        await tester.tap(find.text(l10n.queueMenuMoveToEnd));
        await tester.pumpAndSettle();
        expect(s.queue.current.map((e) => e.episode.guid), ['Q2', 'B1', 'Q1']);
        expect(queueTitles(tester), ['Q2', 'B1', 'Q1']);
      });

      testWidgets('Remove takes it out and offers Undo', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        await openMenu(tester, 'Q2');
        await tester.tap(find.text(l10n.queueMenuRemove));
        await tester.pumpAndSettle();
        expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'B1']);
        expect(find.text(l10n.queueRemoved('Q2')), findsOneWidget);
        await tester.tap(find.text(l10n.queueUndo));
        await tester.pumpAndSettle();
        expect(s.queue.current.map((e) => e.episode.guid), ['Q1', 'Q2', 'B1']);
      });

      testWidgets('Mark as played and Archive write the state', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        await openMenu(tester, 'Q1');
        await tester.tap(find.text(l10n.episodeMenuMarkPlayed));
        await tester.pumpAndSettle();
        expect(s.states.markPlayedCalls, [(alpha.feedUrl, 'Q1')]);
        await openMenu(tester, 'Q2');
        await tester.tap(find.text(l10n.episodeMenuArchive));
        await tester.pumpAndSettle();
        expect(s.states.archiveCalls, [(alpha.feedUrl, 'Q2')]);
      });
    });

    group('Clear', () {
      testWidgets('a quiet text button, with confirmation', (tester) async {
        final s = await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        expect(find.text(l10n.queueClearAction), findsOneWidget);
        expect(find.byTooltip(l10n.queueClear), findsOneWidget);
        await tester.tap(find.text(l10n.queueClearAction));
        await tester.pumpAndSettle();
        expect(find.text(l10n.queueClearConfirmTitle), findsOneWidget);
        expect(s.queue.current, hasLength(3));
      });
    });

    group('footer: what plays after the queue', () {
      final queueQ1 = [(alpha, ep('Q1'))];

      testWidgets('continue with the podcast on and a next episode', (
        tester,
      ) async {
        await openLibrary(tester, playing: true, queued: queueQ1);
        await openQueueFromMini(tester);
        // "Now" is the episode after Q1 in publication order.
        expect(find.text(l10n.queueThenNext('Alpha')), findsOneWidget);
        expect(find.text(l10n.queueStops), findsNothing);
      });

      testWidgets('no next episode: playback stops', (tester) async {
        await openLibrary(tester, playing: true);
        await openQueueFromMini(tester);
        // The queue ends with B1, the only episode of Bravo.
        expect(find.text(l10n.queueStops), findsOneWidget);
        expect(find.textContaining('Then'), findsNothing);
      });

      testWidgets('continue with the podcast off: playback stops', (
        tester,
      ) async {
        await openLibrary(
          tester,
          playing: true,
          queued: queueQ1,
          settings: const PlaybackSettings(continueWithPodcast: false),
        );
        await openQueueFromMini(tester);
        expect(find.text(l10n.queueStops), findsOneWidget);
        expect(find.text(l10n.queueThenNext('Alpha')), findsNothing);
      });

      testWidgets('automatic queue playback off: no footer', (tester) async {
        await openLibrary(
          tester,
          playing: true,
          queued: queueQ1,
          settings: const PlaybackSettings(autoplayQueue: false),
        );
        await openQueueFromMini(tester);
        expect(find.byKey(const ValueKey('queue-footer')), findsNothing);
      });

      testWidgets('it follows the last queued episode', (tester) async {
        final s = await openLibrary(tester, playing: true, queued: queueQ1);
        await openQueueFromMini(tester);
        expect(find.text(l10n.queueThenNext('Alpha')), findsOneWidget);
        await s.queue.addLast(bravo, ep('B1'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.queueStops), findsOneWidget);
      });

      group('device case: dated episodes of one podcast', () {
        final dated = podcastOf(
          'Dated',
          episodes: [
            episodeOf('d3', publishedAt: DateTime.utc(2026, 3, 3)),
            episodeOf('d2', publishedAt: DateTime.utc(2026, 3, 2)),
            episodeOf('d1', publishedAt: DateTime.utc(2026, 3, 1)),
          ],
        );
        Episode d(String guid) =>
            dated.episodes.firstWhere((e) => e.guid == guid);

        testWidgets('queued episode is not the newest: "Then: next"', (
          tester,
        ) async {
          await openLibrary(
            tester,
            playing: true,
            queued: [(dated, d('d2'))],
            podcasts: [alpha, dated],
          );
          await openQueueFromMini(tester);
          expect(find.text(l10n.queueThenNext('Dated')), findsOneWidget);
          expect(find.text(l10n.queueStops), findsNothing);
        });

        testWidgets('queued episode is the newest: playback stops', (
          tester,
        ) async {
          await openLibrary(
            tester,
            playing: true,
            queued: [(dated, d('d3'))],
            podcasts: [alpha, dated],
          );
          await openQueueFromMini(tester);
          expect(find.text(l10n.queueStops), findsOneWidget);
          expect(find.textContaining('Then'), findsNothing);
        });
      });

      testWidgets('no footer for an empty queue', (tester) async {
        await openLibrary(tester, playing: true, queued: const []);
        await openQueueFromMini(tester);
        expect(find.byKey(const ValueKey('queue-footer')), findsNothing);
      });

      for (final locale in ['es', 'ca']) {
        testWidgets('$locale: footer and menu strings', (tester) async {
          final t = lookupAppLocalizations(Locale(locale));
          await openLibrary(
            tester,
            playing: true,
            queued: queueQ1,
            locale: locale,
          );
          await tester.tap(
            find.descendant(
              of: find.byType(MiniPlayer),
              matching: find.byTooltip(t.queueOpen),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(t.queueThenNext('Alpha')), findsOneWidget);
          expect(find.text(t.queueClearAction), findsOneWidget);
          await tester.longPress(row('Q1'));
          await tester.pumpAndSettle();
          expect(find.text(t.queueMenuMoveToEnd), findsOneWidget);
          expect(find.text(t.queueMenuRemove), findsOneWidget);
        });
      }
    });

    group('header and empty state', () {
      testWidgets('the empty state explains how to add episodes', (
        tester,
      ) async {
        await openLibrary(tester, queued: const []);
        await openTab(tester, ShellTab.upNext);
        expect(find.text(l10n.queueEmpty), findsOneWidget);
        expect(
          find.text(
            'Long press an episode and choose Play next or Add to end.',
          ),
          findsOneWidget,
        );
        expect(nowCard, findsNothing);
        expect(find.byKey(const ValueKey('queue-footer')), findsNothing);
      });

      testWidgets('as a tab there is no back button; pushed there is', (
        tester,
      ) async {
        await openLibrary(tester, playing: true);
        await openTab(tester, ShellTab.upNext);
        expect(inScreen(find.byType(BackButton)), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(const ValueKey('queue-title'))).data,
          'Up Next',
        );
        await openTab(tester, ShellTab.library);
        await openQueueFromMini(tester);
        expect(inScreen(find.byType(BackButton)), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(QueueScreen), findsNothing);
      });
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
        expect(find.text(t.queueSummary(4, '1 h 27 min+')), findsOneWidget);
        await s.queue.clear();
        await tester.pumpAndSettle();
        expect(find.text(t.queueEmpty), findsOneWidget);
        expect(find.text(t.queueEmptyHint), findsOneWidget);
      });
    }

    test('plural forms', () {
      for (final code in ['en', 'es', 'ca']) {
        final t = lookupAppLocalizations(Locale(code));
        expect(t.queueSummary(1, 'x'), isNot(contains('1 1')));
        expect(t.queueSummary(1, 'x'), contains('1'));
        expect(t.queueSummary(2, 'x'), contains('2'));
        expect(t.queueSummary(1, 'x'), isNot(t.queueSummary(2, 'x')));
        expect(t.queueSummaryCount(1), isNot(t.queueSummaryCount(2)));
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
      'Previous episode restarts after 30 s, even with an empty queue',
      (tester) async {
        final s = await openPlayer(tester, queued: const []);
        s.player.emit(
          s.player.state.copyWith(position: previousRestartThreshold),
        );
        await tester.tap(find.byTooltip(l10n.playerRestartEpisode));
        await tester.pumpAndSettle();
        expect(s.player.seekCalls.last, Duration.zero);
      },
    );

    testWidgets(
      'Previous episode right after Next goes back and queues the next one',
      (tester) async {
        final s = await openPlayer(tester);
        final first = s.player.state.episode!.guid;
        await tester.tap(find.byTooltip(l10n.playerNextEpisode));
        await tester.pumpAndSettle();
        expect(s.player.state.episode!.guid, isNot(first));
        final second = s.player.state.episode!.guid;
        await tester.tap(find.byTooltip(l10n.playerRestartEpisode));
        await tester.pumpAndSettle();
        expect(s.player.state.episode!.guid, first);
        expect(s.player.seekCalls, isEmpty);
        expect(s.queue.current.first.episode.guid, second);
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
