import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/fake_smart_list_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _listId = '11111111-1111-4111-8111-111111111111';

const _notes =
    'Intro 0:00<br>Topic &amp; more at 12:34<br>On 12:30/2024 and 1:02:03'
    '<br>Beyond the end 2:00:00';

Episode _episode(String guid, {String? description = _notes}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  description: description,
  duration: const Duration(hours: 1, minutes: 30),
  publishedAt: DateTime.utc(2026, 11, 24),
);

final _alpha = podcastOf(
  'Alpha',
  episodes: [_episode('Pilot'), _episode('Bare', description: null)],
);
final _pilot = _alpha.episodes.first;
final _bare = _alpha.episodes.last;

class _Opened {
  _Opened(this.player, this.states);
  final FakeEpisodePlayer player;
  final FakeEpisodeStateRepository states;
}

Future<_Opened> _pump(
  WidgetTester tester, {
  List<(Podcast, Episode)> queued = const [],
  FakeSmartListRepository? lists,
}) async {
  final player = FakeEpisodePlayer();
  final states = FakeEpisodeStateRepository();
  await pumpApp(
    tester,
    FakePodcastRepository([_alpha]),
    player: player,
    episodeStates: states,
    queue: FakeQueueRepository(queued),
    smartLists: lists,
    overrides: [
      smartListClockProvider.overrideWithValue(
        () => DateTime.utc(2026, 11, 25, 12),
      ),
    ],
  );
  return _Opened(player, states);
}

Future<void> _openPodcast(WidgetTester tester) async {
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
}

Future<void> _notesFromMenu(WidgetTester tester, String title) async {
  await tester.longPress(find.widgetWithText(ListTile, title));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.episodeMenuDetails));
  await tester.pumpAndSettle();
}

Finder get _sheet => find.byType(EpisodeDetailScreen);
Finder get _text => find.byKey(const ValueKey('episode-notes-text'));

List<TextSpan> _links(WidgetTester tester) {
  final spans = <TextSpan>[];
  tester.widget<Text>(_text).textSpan!.visitChildren((span) {
    if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
      spans.add(span);
    }
    return true;
  });
  return spans;
}

void _tapLink(WidgetTester tester, String time) {
  final span = _links(tester).firstWhere((s) => s.text == time);
  (span.recognizer! as TapGestureRecognizer).onTap!();
}

PlaybackState _loaded({
  bool playing = true,
  Duration position = Duration.zero,
}) => PlaybackState(
  podcast: _alpha,
  episode: _pilot,
  playing: playing,
  position: position,
  duration: _pilot.duration,
);

void main() {
  group('the detail screen', () {
    testWidgets('shows title, podcast, date · length and plain text', (
      tester,
    ) async {
      await _pump(tester);
      await _openPodcast(tester);
      await _notesFromMenu(tester, 'Pilot');
      expect(_sheet, findsOneWidget);
      expect(
        find.descendant(of: _sheet, matching: find.text('Pilot')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _sheet, matching: find.text('Alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _sheet,
          matching: find.text(
            '${l10n.episodeDate(DateTime.utc(2026, 11, 24))} · 1 h 30 min',
          ),
        ),
        findsOneWidget,
      );
      final text = tester
          .widget<Text>(_text)
          .textSpan!
          .toPlainText(includeSemanticsLabels: false);
      expect(
        text,
        'Intro 0:00\nTopic & more at 12:34\nOn 12:30/2024 and 1:02:03\n'
        'Beyond the end 2:00:00',
      );
      expect(text, isNot(contains('<')));
      expect(text, isNot(contains('&amp;')));
    });

    testWidgets('times within the length are links: underlined, labelled', (
      tester,
    ) async {
      await _pump(tester);
      await _openPodcast(tester);
      await _notesFromMenu(tester, 'Pilot');
      final links = _links(tester);
      expect([for (final s in links) s.text], ['0:00', '12:34', '1:02:03']);
      for (final s in links) {
        expect(s.style?.decoration, TextDecoration.underline);
        expect(s.semanticsLabel, l10n.episodeNotesPlayFrom(s.text!));
      }
      expect(links[1].semanticsLabel, 'Play from 12:34');
    });

    testWidgets('a link seeks when the episode is the loaded one', (
      tester,
    ) async {
      final opened = await _pump(tester);
      await _openPodcast(tester);
      opened.player.emit(_loaded());
      await tester.pumpAndSettle();
      await _notesFromMenu(tester, 'Pilot');
      _tapLink(tester, '12:34');
      await tester.pumpAndSettle();
      expect(opened.player.seekCalls, [
        const Duration(minutes: 12, seconds: 34),
      ]);
      expect(opened.player.playCalls, isEmpty);
    });

    testWidgets('a link starts the episode at that time otherwise', (
      tester,
    ) async {
      final opened = await _pump(tester);
      await _openPodcast(tester);
      await _notesFromMenu(tester, 'Pilot');
      _tapLink(tester, '1:02:03');
      await tester.pumpAndSettle();
      expect(opened.player.playCalls.single.$2.guid, 'Pilot');
      expect(opened.player.seekCalls, isEmpty);
      expect(opened.states.savePositionCalls.single, (
        _alpha.feedUrl,
        'Pilot',
        const Duration(hours: 1, minutes: 2, seconds: 3),
      ));
    });

    testWidgets('another loaded episode: a link starts this one', (
      tester,
    ) async {
      final opened = await _pump(tester);
      await _openPodcast(tester);
      opened.player.emit(
        PlaybackState(podcast: _alpha, episode: _bare, playing: true),
      );
      await tester.pumpAndSettle();
      await _notesFromMenu(tester, 'Pilot');
      _tapLink(tester, '12:34');
      await tester.pumpAndSettle();
      expect(opened.player.seekCalls, isEmpty);
      expect(opened.player.playCalls.single.$2.guid, 'Pilot');
    });

    testWidgets('Play starts an unstarted episode', (tester) async {
      final opened = await _pump(tester);
      await _openPodcast(tester);
      await _notesFromMenu(tester, 'Pilot');
      final button = find.byKey(const ValueKey('episode-detail-play'));
      expect(
        find.descendant(of: button, matching: find.text(l10n.playerPlay)),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(opened.player.playCalls.single.$2.guid, 'Pilot');
    });

    testWidgets('Resume for a started episode (saved position)', (
      tester,
    ) async {
      final opened = await _pump(tester);
      opened.states.seed(
        _alpha.feedUrl,
        'Pilot',
        const EpisodeState(position: Duration(minutes: 5)),
      );
      await _openPodcast(tester);
      await _notesFromMenu(tester, 'Pilot');
      final button = find.byKey(const ValueKey('episode-detail-play'));
      expect(
        find.descendant(
          of: button,
          matching: find.text(l10n.episodeNotesResume),
        ),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(opened.player.playCalls.single.$2.guid, 'Pilot');
    });

    testWidgets('Resume continues the loaded paused episode', (tester) async {
      final opened = await _pump(tester);
      await _openPodcast(tester);
      opened.player.emit(
        _loaded(playing: false, position: const Duration(minutes: 3)),
      );
      await tester.pumpAndSettle();
      await _notesFromMenu(tester, 'Pilot');
      await tester.tap(find.byKey(const ValueKey('episode-detail-play')));
      await tester.pumpAndSettle();
      expect(opened.player.resumeCalls, 1);
      expect(opened.player.playCalls, isEmpty);
    });

    testWidgets('an episode without notes shows the empty state', (
      tester,
    ) async {
      await _pump(tester);
      await _openPodcast(tester);
      await _notesFromMenu(tester, 'Bare');
      expect(_sheet, findsOneWidget);
      expect(find.text(l10n.episodeNotesEmpty), findsOneWidget);
      expect(_text, findsNothing);
    });
  });

  group('entry points', () {
    testWidgets('the player has a Notes button when there is a description', (
      tester,
    ) async {
      final opened = await _pump(tester);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      opened.player.emit(_loaded());
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-card')));
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
      expect(_links(tester), hasLength(3));
    });

    testWidgets('the player has no Notes button without a description', (
      tester,
    ) async {
      final opened = await _pump(tester);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      opened.player.emit(
        PlaybackState(podcast: _alpha, episode: _bare, playing: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notes-card')), findsNothing);
      expect(find.byKey(const ValueKey('transcript-card')), findsNothing);
      expect(find.byTooltip(l10n.playerSleepTimer), findsOneWidget);
    });

    testWidgets('a smart list row menu opens the detail screen', (
      tester,
    ) async {
      await _pump(
        tester,
        lists: FakeSmartListRepository([
          const SmartList(
            id: _listId,
            name: 'Morning',
            colour: SmartListColour.sky,
            definition: SmartListDefinition(states: [SmartListState.unplayed]),
          ),
        ]),
      );
      await openTab(tester, ShellTab.home);
      await tester.tap(find.byKey(const ValueKey('smart-list-$_listId')));
      await tester.pumpAndSettle();
      await _notesFromMenu(tester, 'Pilot');
      expect(_sheet, findsOneWidget);
      expect(_links(tester), hasLength(3));
    });

    testWidgets('a queue row menu opens the detail screen', (tester) async {
      await _pump(tester, queued: [(_alpha, _pilot)]);
      await openTab(tester, ShellTab.upNext);
      await _notesFromMenu(tester, 'Pilot');
      expect(_sheet, findsOneWidget);
      expect(_links(tester), hasLength(3));
    });
  });

  testWidgets('the meta line shows the length, not the time left', (
    tester,
  ) async {
    final opened = await _pump(tester);
    opened.states.seed(
      _alpha.feedUrl,
      'Pilot',
      const EpisodeState(position: Duration(minutes: 30)),
    );
    await _openPodcast(tester);
    await _notesFromMenu(tester, 'Pilot');
    final sheet = find.byType(EpisodeDetailScreen);
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: sheet, matching: find.byType(Text)),
        )
        .map((w) => w.data)
        .whereType<String>();
    expect(
      texts.where(
        (t) => t.startsWith(l10n.episodeDate(DateTime.utc(2026, 11, 24))),
      ),
      ['${l10n.episodeDate(DateTime.utc(2026, 11, 24))} · 1 h 30 min'],
    );
  });
}
