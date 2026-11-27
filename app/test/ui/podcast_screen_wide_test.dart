import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_bookmark_repository.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Episode _episode(String guid, {String? description}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  description: description,
  duration: const Duration(hours: 1, minutes: 11),
  publishedAt: DateTime.utc(2026, 11, 22),
);

final _alpha = podcastOf(
  'Alpha',
  episodes: [
    _episode('Pilot', description: 'Guest at 12:34 and calls at 51:20.'),
    _episode('Two', description: 'Second notes'),
  ],
);

class _Env {
  _Env(this.player, this.states, this.queue);
  final FakeEpisodePlayer player;
  final FakeEpisodeStateRepository states;
  final FakeQueueRepository queue;
}

/// Opens Alpha's podcast screen in a window [width] wide (dpr 1).
Future<_Env> _open(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1000);
  addTearDown(tester.view.reset);
  final env = _Env(
    FakeEpisodePlayer(),
    FakeEpisodeStateRepository(),
    FakeQueueRepository(),
  );
  await pumpApp(
    tester,
    FakePodcastRepository([_alpha]),
    player: env.player,
    episodeStates: env.states,
    queue: env.queue,
    bookmarks: FakeBookmarkRepository([
      Bookmark(
        id: '3f2504e0-4f89-41d3-9a0c-000000000001',
        feedUrl: _alpha.feedUrl,
        guid: 'Pilot',
        position: const Duration(minutes: 12, seconds: 34),
        note: 'The surprise guest',
        createdAt: DateTime.utc(2026, 11, 20, 12),
      ),
    ]),
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  return env;
}

Finder _row(String title) => find.widgetWithText(ListTile, title);
Finder _unfold(String guid) => find.byKey(ValueKey('episode-unfold-$guid'));
Finder _inUnfold(String guid, Finder f) =>
    find.descendant(of: _unfold(guid), matching: f);

Future<void> _tapRow(WidgetTester tester, String title) async {
  await tester.ensureVisible(_row(title));
  await tester.pump();
  await tester.tap(_row(title));
  await tester.pumpAndSettle();
}

void main() {
  group('wide screen (>= 640 dp of its own width): rows unfold inline', () {
    testWidgets('a tap unfolds actions, notes and bookmarks, no push', (
      tester,
    ) async {
      await _open(tester, 1100);
      expect(_unfold('Pilot'), findsNothing);
      await _tapRow(tester, 'Pilot');
      expect(find.byType(EpisodeDetailScreen), findsNothing);
      expect(_unfold('Pilot'), findsOneWidget);
      for (final label in [
        l10n.playerPlay,
        l10n.episodeFullDetails,
        l10n.episodeMenuPlayNext,
        l10n.episodeMenuAddLast,
        l10n.episodeDownload,
        l10n.episodeMenuMarkPlayed,
        l10n.episodeMenuArchive,
        l10n.episodeNotes,
      ]) {
        expect(
          _inUnfold('Pilot', find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }
      expect(
        _inUnfold('Pilot', find.textContaining('The surprise guest')),
        findsOneWidget,
      );
      expect(
        _inUnfold('Pilot', find.byKey(const ValueKey('episode-notes-text'))),
        findsOneWidget,
      );
    });

    testWidgets('a second tap collapses the row', (tester) async {
      await _open(tester, 1100);
      await _tapRow(tester, 'Pilot');
      await _tapRow(tester, 'Pilot');
      expect(_unfold('Pilot'), findsNothing);
      expect(find.byType(EpisodeDetailScreen), findsNothing);
    });

    testWidgets('one row is unfolded at a time', (tester) async {
      await _open(tester, 1100);
      await _tapRow(tester, 'Pilot');
      await _tapRow(tester, 'Two');
      expect(_unfold('Pilot'), findsNothing);
      expect(_unfold('Two'), findsOneWidget);
    });

    testWidgets('the link opens the episode detail screen', (tester) async {
      await _open(tester, 1100);
      await _tapRow(tester, 'Pilot');
      await tester.tap(find.text(l10n.episodeFullDetails));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });

    testWidgets('Play in the unfolded row plays, without the full player', (
      tester,
    ) async {
      final env = await _open(tester, 1100);
      await _tapRow(tester, 'Pilot');
      await tester.tap(find.byKey(const ValueKey('episode-unfold-play-Pilot')));
      await tester.pumpAndSettle();
      expect(env.player.playCalls.single.$2.guid, 'Pilot');
      expect(find.byType(EpisodeDetailScreen), findsNothing);
      expect(find.byKey(const ValueKey('episode-unfold-play-Pilot')), findsOne);
    });

    testWidgets('actions use the repositories; times in notes play there', (
      tester,
    ) async {
      final env = await _open(tester, 1100);
      await _tapRow(tester, 'Pilot');
      await tester.tap(
        _inUnfold('Pilot', find.text(l10n.episodeMenuMarkPlayed)),
      );
      await tester.pumpAndSettle();
      expect(env.states.markPlayedCalls.single.$2, 'Pilot');
      await tester.tap(_inUnfold('Pilot', find.text(l10n.episodeMenuAddLast)));
      await tester.pumpAndSettle();
      expect(env.queue.current.single.episode.guid, 'Pilot');
      final notes = tester.widget<Text>(
        _inUnfold('Pilot', find.byKey(const ValueKey('episode-notes-text'))),
      );
      TapGestureRecognizer? link;
      notes.textSpan!.visitChildren((span) {
        if (span is TextSpan &&
            span.text == '12:34' &&
            span.recognizer is TapGestureRecognizer) {
          link = span.recognizer! as TapGestureRecognizer;
        }
        return true;
      });
      link!.onTap!();
      await tester.pump();
      expect(env.player.playCalls.last.$2.guid, 'Pilot');
    });

    testWidgets('selection mode still toggles instead of unfolding', (
      tester,
    ) async {
      await _open(tester, 1100);
      await tester.tap(find.byTooltip(l10n.episodeSelect));
      await tester.pumpAndSettle();
      await tester.tap(_row('Pilot'));
      await tester.pumpAndSettle();
      expect(_unfold('Pilot'), findsNothing);
      expect(find.byKey(const ValueKey('select-Pilot')), findsOneWidget);
    });

    testWidgets('no table header or columns below the large class', (
      tester,
    ) async {
      await _open(tester, 1100);
      expect(find.byKey(const ValueKey('episode-table-header')), findsNothing);
    });
  });

  group('large window: table', () {
    testWidgets('header row with Episode, Date and Duration', (tester) async {
      await _open(tester, 1400);
      final header = find.byKey(const ValueKey('episode-table-header'));
      expect(header, findsOneWidget);
      for (final label in [
        l10n.podcastColumnEpisode,
        l10n.podcastColumnDate,
        l10n.podcastColumnDuration,
      ]) {
        expect(
          find.descendant(of: header, matching: find.text(label.toUpperCase())),
          findsOneWidget,
        );
      }
      // The row carries date and duration in columns, not in the meta line.
      expect(
        find.descendant(
          of: _row('Pilot'),
          matching: find.text(l10n.episodeDate(DateTime.utc(2026, 11, 22))),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _row('Pilot'), matching: find.text('1 h 11 min')),
        findsOneWidget,
      );
    });

    testWidgets('a tap still unfolds in the table', (tester) async {
      await _open(tester, 1400);
      await _tapRow(tester, 'Pilot');
      expect(_unfold('Pilot'), findsOneWidget);
    });
  });

  group('the threshold is the screen width, not the window', () {
    testWidgets('a medium window with the rail leaves room to unfold', (
      tester,
    ) async {
      // 800 dp window: the rail takes its share, the screen keeps > 640.
      await _open(tester, 800);
      await _tapRow(tester, 'Pilot');
      expect(find.byType(EpisodeDetailScreen), findsNothing);
      expect(_unfold('Pilot'), findsOneWidget);
    });

    testWidgets('a screen under 640 still opens the detail', (tester) async {
      // 680 dp window minus the rail: under 640 for the screen.
      await _open(tester, 680);
      await _tapRow(tester, 'Pilot');
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });
  });

  group('narrow screen', () {
    testWidgets('a tap opens the detail screen, as before', (tester) async {
      await _open(tester, 599);
      await _tapRow(tester, 'Pilot');
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(_unfold('Pilot'), findsNothing);
    });

    testWidgets('no table header', (tester) async {
      await _open(tester, 599);
      expect(find.byKey(const ValueKey('episode-table-header')), findsNothing);
    });
  });
}
