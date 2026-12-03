import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/fake_smart_list_repository.dart';
import '../support/pump_app.dart';

const _listId = '11111111-1111-4111-8111-111111111111';

class _Opened {
  _Opened(this.states, this.downloads, this.queue, this.player);
  final FakeEpisodeStateRepository states;
  final FakeDownloadManager downloads;
  final FakeQueueRepository queue;
  final FakeEpisodePlayer player;
}

/// One screen under test. Its episodes are shown as [ids] (a, b, c in that
/// order): `a` untouched, `b` played, `c` downloaded.
class _Screen {
  const _Screen(this.name, this.ids, this.open);
  final String name;
  final List<String> ids;
  final Future<_Opened> Function(
    WidgetTester tester, {
    List<(String, EpisodeState)> states,
    List<String> queued,
  })
  open;
}

final _alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('e1', publishedAt: DateTime.utc(2026, 11, 24)),
    episodeOf('e2', publishedAt: DateTime.utc(2026, 11, 22)),
    episodeOf('e3', publishedAt: DateTime.utc(2026, 11, 20)),
  ],
);
final _bravo = podcastOf(
  'Bravo',
  episodes: [episodeOf('B1', publishedAt: DateTime.utc(2026, 11, 23))],
);

EpisodeDownload _downloaded(Uri feed, String guid) => EpisodeDownload(
  feedUrl: feed,
  guid: guid,
  status: DownloadStatus.downloaded,
  bytes: 10,
  totalBytes: 10,
  createdAt: DateTime.utc(2026, 5, 1),
);

Future<_Opened> _pump(
  WidgetTester tester, {
  required List podcasts,
  required Uri downloadedFeed,
  required String downloadedGuid,
  required List<(Uri, String, EpisodeState)> states,
  required List<(Uri, String)> queued,
  FakeSmartListRepository? lists,
}) async {
  final seeded = FakeEpisodeStateRepository();
  for (final (feed, guid, state) in states) {
    seeded.seed(feed, guid, state);
  }
  final d = FakeDownloadManager([_downloaded(downloadedFeed, downloadedGuid)]);
  final all = [
    ..._alpha.episodes.map((e) => (_alpha, e)),
    (_bravo, _bravo.episodes.single),
  ];
  final q = FakeQueueRepository([
    for (final (feed, guid) in queued)
      for (final (p, e) in all)
        if (p.feedUrl == feed && e.guid == guid) (p, e),
  ]);
  final p = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([_alpha, _bravo]),
    episodeStates: seeded,
    downloads: d,
    queue: q,
    player: p,
    smartLists: lists,
    overrides: [
      smartListClockProvider.overrideWithValue(
        () => DateTime.utc(2026, 11, 25, 12),
      ),
    ],
  );
  return _Opened(seeded, d, q, p);
}

final _podcastScreen = _Screen('podcast screen', ['e1', 'e2', 'e3'], (
  tester, {
  states = const [],
  queued = const [],
}) async {
  final opened = await _pump(
    tester,
    podcasts: [_alpha],
    downloadedFeed: _alpha.feedUrl,
    downloadedGuid: 'e3',
    states: [
      (
        _alpha.feedUrl,
        'e2',
        EpisodeState(played: true, playedAt: DateTime.utc(2026, 11, 23)),
      ),
      for (final (g, s) in states) (_alpha.feedUrl, g, s),
    ],
    queued: [for (final g in queued) (_alpha.feedUrl, g)],
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  return opened;
});

// Newest first: A1 (24 Nov)... here a = e1-like A1, b = B1 (played), c = A2.
final _listScreen = _Screen('smart list screen', ['A1', 'B1', 'A2'], (
  tester, {
  states = const [],
  queued = const [],
}) async {
  final a = podcastOf(
    'Alpha',
    episodes: [
      episodeOf('A1', publishedAt: DateTime.utc(2026, 11, 24)),
      episodeOf('A2', publishedAt: DateTime.utc(2026, 11, 20)),
    ],
  );
  final lists = FakeSmartListRepository([
    const SmartList(
      id: _listId,
      name: 'Morning',
      colour: SmartListColour.sky,
      definition: SmartListDefinition(
        states: [
          SmartListState.unplayed,
          SmartListState.inProgress,
          SmartListState.played,
        ],
      ),
    ),
  ]);
  final seeded = FakeEpisodeStateRepository();
  seeded.seed(
    _bravo.feedUrl,
    'B1',
    EpisodeState(played: true, playedAt: DateTime.utc(2026, 11, 23)),
  );
  for (final (g, s) in states) {
    seeded.seed(a.feedUrl, g, s);
  }
  final d = FakeDownloadManager([_downloaded(a.feedUrl, 'A2')]);
  final q = FakeQueueRepository([
    for (final g in queued) (a, a.episodes.firstWhere((e) => e.guid == g)),
  ]);
  final p = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([a, _bravo]),
    episodeStates: seeded,
    downloads: d,
    queue: q,
    player: p,
    smartLists: lists,
    overrides: [
      smartListClockProvider.overrideWithValue(
        () => DateTime.utc(2026, 11, 25, 12),
      ),
    ],
  );
  await openTab(tester, ShellTab.home);
  await tester.tap(find.byKey(const ValueKey('smart-list-$_listId')));
  await tester.pumpAndSettle();
  return _Opened(seeded, d, q, p);
});

Finder _row(String title) => find.widgetWithText(ListTile, title);
Finder _button(String name) => find.byKey(ValueKey('bulk-$name'));
bool _enabled(WidgetTester tester, String name) =>
    tester.widget<TextButton>(_button(name)).onPressed != null;

Future<void> _enter(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Select'));
  await tester.pumpAndSettle();
}

Future<void> _toggle(WidgetTester tester, String title) async {
  await tester.tap(_row(title));
  await tester.pumpAndSettle();
}

Future<void> _tapBulk(WidgetTester tester, String name) async {
  await tester.tap(_button(name));
  // A queued download shows a spinner that never settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _undo(WidgetTester tester) async {
  await tester.tap(find.text('Undo'));
  await tester.pumpAndSettle();
}

List<String> _queue(_Opened o) => [
  for (final e in o.queue.current) e.episode.guid,
];

void main() {
  for (final screen in [_podcastScreen, _listScreen]) {
    final [a, b, c] = screen.ids;
    group(screen.name, () {
      testWidgets('Select in the header enters the mode; Cancel leaves it', (
        tester,
      ) async {
        await screen.open(tester);
        expect(find.byKey(ValueKey('select-$a')), findsNothing);

        await _enter(tester);
        expect(find.text('0 selected'), findsOneWidget);
        expect(find.text('Select all'), findsOneWidget);
        for (final id in screen.ids) {
          expect(find.byKey(ValueKey('select-$id')), findsOneWidget);
          expect(
            find.byKey(ValueKey('play-$id')),
            findsNothing,
            reason: 'per-row play is off',
          );
        }
        expect(find.byType(Dismissible), findsNothing, reason: 'swipe is off');
        expect(find.byIcon(Icons.radio_button_unchecked), findsWidgets);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.textContaining('selected'), findsNothing);
        expect(find.byKey(ValueKey('select-$a')), findsNothing);
        expect(find.byKey(ValueKey('play-$a')), findsOneWidget);
      });

      testWidgets('long-press menu Select starts with that row; tap toggles', (
        tester,
      ) async {
        await screen.open(tester);
        await tester.longPress(_row(b));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();

        expect(find.text('1 selected'), findsOneWidget);
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: find.byKey(ValueKey('select-$b')),
                  matching: find.byType(Icon),
                ),
              )
              .icon,
          Icons.check_circle,
        );

        await _toggle(tester, a);
        expect(find.text('2 selected'), findsOneWidget);
        await _toggle(tester, a);
        await _toggle(tester, b);
        expect(find.text('0 selected'), findsOneWidget);
        expect(
          find.text('Select all'),
          findsOneWidget,
          reason: 'still in the mode',
        );
      });

      testWidgets('a right-click in the mode toggles, like a tap', (
        tester,
      ) async {
        await screen.open(tester);
        await _enter(tester);
        await tester.tap(_row(a), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(find.text('Select'), findsNothing, reason: 'no menu opened');
        await tester.tap(_row(a), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('0 selected'), findsOneWidget);
      });

      testWidgets('the check circle uses the text colour, not amber', (
        tester,
      ) async {
        await screen.open(tester);
        await _enter(tester);
        await _toggle(tester, a);
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(ValueKey('select-$a')),
            matching: find.byType(Icon),
          ),
        );
        final theme = Theme.of(tester.element(find.byType(Scaffold).last));
        expect(icon.color, theme.colorScheme.onSurface);
        expect(icon.color, isNot(theme.colorScheme.primary));
      });

      testWidgets('system back leaves the mode first, then the screen', (
        tester,
      ) async {
        await screen.open(tester);
        await _enter(tester);
        await _toggle(tester, a);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.textContaining('selected'), findsNothing);
        expect(_row(a), findsOneWidget, reason: 'still on the screen');
        expect(find.byKey(ValueKey('select-$a')), findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_row(a), findsNothing, reason: 'left the screen');
      });

      testWidgets('Select all picks every shown row', (tester) async {
        await screen.open(tester);
        await _enter(tester);
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        expect(find.text('3 selected'), findsOneWidget);
      });

      testWidgets('Play next keeps the shown order at the front; no Undo', (
        tester,
      ) async {
        final o = await screen.open(tester, queued: [c]);
        await _enter(tester);
        await _toggle(tester, b);
        await _toggle(tester, a);
        await _tapBulk(tester, 'playNext');

        expect(_queue(o), [a, b, c]);
        expect(
          find.textContaining('selected'),
          findsNothing,
          reason: 'mode is over',
        );
        expect(find.text('2 episodes will play next'), findsOneWidget);
        expect(find.text('Undo'), findsNothing);
      });

      testWidgets('Add to end queues in the shown order; no Undo', (
        tester,
      ) async {
        final o = await screen.open(tester);
        await _enter(tester);
        await _toggle(tester, b);
        await _toggle(tester, a);
        await _tapBulk(tester, 'addLast');

        expect(_queue(o), [a, b]);
        expect(
          find.text('2 episodes added to the end of the queue'),
          findsOneWidget,
        );
        expect(find.text('Undo'), findsNothing);
      });

      testWidgets('episodes already in Up Next are left where they are', (
        tester,
      ) async {
        final o = await screen.open(tester, queued: [c]);
        await _enter(tester);
        await _toggle(tester, a);
        await _toggle(tester, c);
        await _tapBulk(tester, 'addLast');
        expect(_queue(o), [c, a]);
        expect(
          find.text('1 episode added to the end of the queue'),
          findsOneWidget,
        );
      });

      testWidgets('a failing repository stops the action, leaves the mode '
          'and shows an error', (tester) async {
        final o = await screen.open(tester);
        o.states.error = StateError('disk full');
        await _enter(tester);
        await _toggle(tester, b);
        await _tapBulk(tester, 'markUnplayed');

        expect(find.textContaining('selected'), findsNothing);
        expect(
          find.text('Could not apply the action. Try again.'),
          findsOneWidget,
        );
        expect(find.text('Undo'), findsNothing);
      });

      testWidgets('Download takes only the episodes not downloaded', (
        tester,
      ) async {
        final o = await screen.open(tester);
        await _enter(tester);
        await _toggle(tester, a);
        await _toggle(tester, c);
        expect(_enabled(tester, 'download'), isTrue);
        await _tapBulk(tester, 'download');

        expect(o.downloads.enqueueCalls.map((x) => x.$2.guid), [a]);
        expect(find.textContaining('selected'), findsNothing);
      });

      testWidgets(
        'Delete download takes only the downloaded ones and is off when none is',
        (tester) async {
          final o = await screen.open(tester);
          await _enter(tester);
          await _toggle(tester, a);
          expect(_enabled(tester, 'deleteDownload'), isFalse);
          expect(_enabled(tester, 'download'), isTrue);
          await _toggle(tester, c);
          expect(_enabled(tester, 'deleteDownload'), isTrue);
          await _tapBulk(tester, 'deleteDownload');

          expect(o.downloads.deleteCalls.map((x) => x.$2), [c]);
        },
      );

      testWidgets('Archive applies to the selected only; Undo unarchives', (
        tester,
      ) async {
        final o = await screen.open(tester);
        await _enter(tester);
        await _toggle(tester, a);
        await _toggle(tester, b);
        expect(find.byKey(const ValueKey('bulk-unarchive')), findsNothing);
        await _tapBulk(tester, 'archive');

        expect(o.states.archiveCalls.map((x) => x.$2).toSet(), {a, b});
        expect(find.text('2 episodes archived'), findsOneWidget);
        await _undo(tester);
        expect(o.states.unarchiveCalls.map((x) => x.$2).toSet(), {a, b});
      });

      testWidgets('Mark played and Undo (previous states come back)', (
        tester,
      ) async {
        final o = await screen.open(tester, states: []);
        await _enter(tester);
        await _toggle(tester, a);
        await _toggle(tester, b);
        await _tapBulk(tester, 'markPlayed');

        // b was already played: only a is touched.
        expect(o.states.markPlayedCalls.map((x) => x.$2), [a]);
        expect(find.text('1 episode marked as played'), findsOneWidget);
        await _undo(tester);
        expect(o.states.restoreCalls.map((x) => x.$2), [a]);
        expect(o.states.restoreCalls.single.$3, const EpisodeState());
      });

      testWidgets('Mark unplayed and Undo; off when nothing is played', (
        tester,
      ) async {
        final o = await screen.open(tester);
        final feed = screen.name == 'podcast screen'
            ? _alpha.feedUrl
            : _bravo.feedUrl;
        final before = await o.states.get(feed, b);
        await _enter(tester);
        await _toggle(tester, a);
        expect(_enabled(tester, 'markUnplayed'), isFalse);
        await _toggle(tester, b);
        expect(_enabled(tester, 'markUnplayed'), isTrue);
        await _tapBulk(tester, 'markUnplayed');

        expect(o.states.markUnplayedCalls.map((x) => x.$2), [b]);
        expect(find.text('1 episode marked as unplayed'), findsOneWidget);
        await _undo(tester);
        expect(await o.states.get(feed, b), before);
        expect(before.playedAt, isNotNull);
        expect(o.states.markPlayedCalls, isEmpty);
      });

      testWidgets('the bar says Mark as played / Mark as unplayed, like the '
          'row menu', (tester) async {
        await screen.open(tester);
        await _enter(tester);
        expect(
          find.descendant(
            of: _button('markPlayed'),
            matching: find.text('Mark as played'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _button('markUnplayed'),
            matching: find.text('Mark as unplayed'),
          ),
          findsOneWidget,
        );
        expect(find.text('Mark played'), findsNothing);
        expect(find.text('Mark unplayed'), findsNothing);
      });

      testWidgets('every action is off while nothing is selected', (
        tester,
      ) async {
        await screen.open(tester);
        await _enter(tester);
        for (final n in [
          'playNext',
          'addLast',
          'download',
          'deleteDownload',
          'markPlayed',
          'markUnplayed',
          'archive',
        ]) {
          expect(_enabled(tester, n), isFalse, reason: n);
        }
      });
    });
  }

  group('podcast screen only', () {
    testWidgets('Select all follows the tab and the search', (tester) async {
      await _podcastScreen.open(tester);
      // All tab shows e1, e2, e3. Unplayed tab hides the played e2.
      await tester.tap(find.byKey(const ValueKey('tab-unplayed')));
      await tester.pumpAndSettle();
      await _enter(tester);
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('episode-search')),
        'e3',
      );
      await tester.pumpAndSettle();
      await _enter(tester);
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
    });

    testWidgets(
      'in Show archived the bar offers Unarchive, and Undo archives again',
      (tester) async {
        final o = await _podcastScreen.open(
          tester,
          states: [('e1', const EpisodeState(archived: true))],
        );
        await tester.tap(find.byTooltip('Filter'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show archived'));
        await tester.pumpAndSettle();

        await _enter(tester);
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('bulk-archive')), findsNothing);
        await _tapBulk(tester, 'unarchive');

        expect(o.states.unarchiveCalls.map((x) => x.$2), ['e1']);
        expect(find.text('1 episode unarchived'), findsOneWidget);
        await _undo(tester);
        expect(o.states.archiveCalls.map((x) => x.$2), ['e1']);
      },
    );

    testWidgets(
      'the row menu offers Mark as unplayed for a played episode only',
      (tester) async {
        final o = await _podcastScreen.open(tester);
        await tester.longPress(_row('e2'));
        await tester.pumpAndSettle();
        expect(find.text('Mark as played'), findsNothing);
        await tester.tap(find.text('Mark as unplayed'));
        await tester.pumpAndSettle();
        expect(o.states.markUnplayedCalls.map((x) => x.$2), ['e2']);
        expect((await o.states.get(_alpha.feedUrl, 'e2')).played, isFalse);

        await tester.longPress(_row('e1'));
        await tester.pumpAndSettle();
        expect(find.text('Mark as unplayed'), findsNothing);
        expect(find.text('Mark as played'), findsOneWidget);
      },
    );
  });

  testWidgets('selection strings exist in Spanish and Catalan with plurals', (
    tester,
  ) async {
    for (final code in ['es', 'ca']) {
      final l = lookupAppLocalizations(Locale(code));
      expect(l.selectionCount(1), isNot(l.selectionCount(2)));
      expect(l.selectionArchived(1), isNot(l.selectionArchived(2)));
      expect(l.episodeMenuMarkUnplayed, isNotEmpty);
    }
  });

  group('a view with archived episodes', () {
    testWidgets(
      'a mixed selection offers Archive and Unarchive, each on its own '
      'episodes, with Undo',
      (tester) async {
        final states = FakeEpisodeStateRepository()
          ..seed(_alpha.feedUrl, 'e2', const EpisodeState(archived: true));
        await pumpApp(
          tester,
          FakePodcastRepository([_alpha]),
          episodeStates: states,
          smartLists: FakeSmartListRepository([
            const SmartList(
              id: _listId,
              name: 'Mixed',
              colour: SmartListColour.sky,
              definition: SmartListDefinition(
                states: [SmartListState.unplayed],
                includeArchived: true,
              ),
            ),
          ]),
          overrides: [
            smartListClockProvider.overrideWithValue(
              () => DateTime.utc(2026, 11, 25, 12),
            ),
          ],
        );
        await openTab(tester, ShellTab.home);
        await tester.tap(find.byKey(const ValueKey('smart-list-$_listId')));
        await tester.pumpAndSettle();
        await _enter(tester);
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('bulk-archive')), findsOneWidget);
        expect(find.byKey(const ValueKey('bulk-unarchive')), findsOneWidget);

        await _tapBulk(tester, 'unarchive');
        expect(states.unarchiveCalls.map((x) => x.$2), ['e2']);
        expect(states.archiveCalls, isEmpty);
        await _undo(tester);
        expect(states.archiveCalls.map((x) => x.$2), ['e2']);

        states.archiveCalls.clear();
        await tester.pumpAndSettle();
        await _enter(tester);
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        await _tapBulk(tester, 'archive');
        expect(states.archiveCalls.map((x) => x.$2), ['e1', 'e3']);
      },
    );
  });
}
