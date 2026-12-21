import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/bookmarks/bookmarks_screen.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_scrubber.dart';
import 'package:blackholecast/ui/widgets/empty_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_bookmark_repository.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/local_file_samples.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Episode _episode(String guid, {String? description}) => Episode(
  guid: guid,
  title: 'Title $guid',
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  description: description,
  duration: const Duration(hours: 1),
);

final _alpha = podcastOf(
  'Alpha',
  episodes: [
    _episode('pilot', description: 'Some notes'),
    _episode('bare'),
  ],
);
final _beta = podcastOf('Beta', episodes: [_episode('b1')]);

Bookmark _bookmark(
  int n,
  Podcast podcast,
  String guid,
  int seconds, {
  String note = '',
}) => Bookmark(
  id: '3f2504e0-4f89-41d3-9a0c-${n.toString().padLeft(12, '0')}',
  feedUrl: podcast.feedUrl,
  guid: guid,
  position: Duration(seconds: seconds),
  note: note,
  createdAt: DateTime.utc(2026, 11, 20, 12, n),
);

class _Opened {
  _Opened(this.player, this.states, this.bookmarks);
  final FakeEpisodePlayer player;
  final FakeEpisodeStateRepository states;
  final FakeBookmarkRepository bookmarks;
}

Future<_Opened> _pump(
  WidgetTester tester, [
  List<Bookmark> initial = const [],
]) async {
  final player = FakeEpisodePlayer();
  final states = FakeEpisodeStateRepository();
  final bookmarks = FakeBookmarkRepository(initial);
  await pumpApp(
    tester,
    FakePodcastRepository([_alpha, _beta]),
    player: player,
    episodeStates: states,
    bookmarks: bookmarks,
  );
  return _Opened(player, states, bookmarks);
}

PlaybackState _loaded(Duration position, {Episode? episode}) => PlaybackState(
  podcast: _alpha,
  episode: episode ?? _alpha.episodes.first,
  playing: true,
  position: position,
  duration: const Duration(hours: 1),
);

/// Opens the full player with the first Alpha episode loaded.
Future<void> _openPlayer(
  WidgetTester tester,
  _Opened o, {
  Duration position = const Duration(minutes: 12, seconds: 34),
}) async {
  o.player.emit(_loaded(position));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
}

Future<void> _openBookmarksScreen(WidgetTester tester) async {
  await openHomeActivity(tester, 'bookmarks');
  await tester.pumpAndSettle();
}

Finder get _noteField => find.byKey(const ValueKey('bookmark-note-field'));

void main() {
  group('My files', () {
    final file = localFileOf('a', title: 'Lecture', album: 'Course');
    Bookmark onFile(String id, int seconds) => Bookmark(
      id: '3f2504e0-4f89-41d3-9a0c-0000000000a1',
      feedUrl: localFilesFeedUrl,
      guid: id,
      position: Duration(seconds: seconds),
      note: 'proof',
      createdAt: DateTime.utc(2026, 11, 20, 12),
    );

    testWidgets('a bookmark on a file shows its title and a tap plays it '
        'from that moment', (tester) async {
      final player = FakeEpisodePlayer();
      await pumpApp(
        tester,
        FakePodcastRepository([_alpha]),
        player: player,
        bookmarks: FakeBookmarkRepository([onFile('a', 90)]),
        localFiles: FakeLocalFileLibrary([file]),
      );
      await _openBookmarksScreen(tester);
      expect(find.text('Lecture'), findsOneWidget);
      expect(find.text(l10n.bookmarkUnavailable), findsNothing);
      await tester.tap(find.text('proof'));
      await tester.pumpAndSettle();
      expect(player.playCalls.single.$1.feedUrl, localFilesFeedUrl);
      expect(player.playCalls.single.$2.guid, 'a');
    });

    testWidgets('a bookmark whose file is gone is unavailable, like an '
        'episode that left the feed', (tester) async {
      final player = FakeEpisodePlayer();
      await pumpApp(
        tester,
        FakePodcastRepository([_alpha]),
        player: player,
        bookmarks: FakeBookmarkRepository([onFile('gone', 90)]),
        localFiles: FakeLocalFileLibrary([file]),
      );
      await _openBookmarksScreen(tester);
      expect(find.text(l10n.bookmarkUnavailable), findsOneWidget);
    });
  });

  group('player', () {
    testWidgets('the button saves a bookmark at the position, no note', (
      tester,
    ) async {
      final o = await _pump(tester);
      await _openPlayer(tester, o);
      await tester.tap(find.byKey(const ValueKey('player-bookmark')));
      await tester.pumpAndSettle();
      final saved = o.bookmarks.current.single;
      expect(saved.guid, 'pilot');
      expect(saved.feedUrl, _alpha.feedUrl);
      expect(saved.position, const Duration(minutes: 12, seconds: 34));
      expect(saved.note, '');
      expect(find.text(l10n.bookmarkSaved('12:34')), findsOneWidget);
      expect(find.text(l10n.bookmarkAddNote), findsOneWidget);
      expect(_noteField, findsNothing, reason: 'saved instantly, no editor');
    });

    testWidgets('Add note opens the editor and saves the note', (tester) async {
      final o = await _pump(tester);
      await _openPlayer(tester, o);
      await tester.tap(find.byKey(const ValueKey('player-bookmark')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkAddNote));
      await tester.pumpAndSettle();
      await tester.enterText(_noteField, 'great point');
      await tester.tap(find.byKey(const ValueKey('bookmark-note-save')));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, 'great point');
      expect(_noteField, findsNothing);
    });

    testWidgets('marks sit at the bookmarked positions only', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 600, note: 'x'),
        _bookmark(2, _alpha, 'bare', 60),
        _bookmark(3, _beta, 'b1', 60),
      ]);
      await _openPlayer(tester, o);
      final marks = tester.widget<BookmarkMarks>(
        find.byKey(const ValueKey('bookmark-marks')),
      );
      expect(marks.fractions, [600 / 3600]);
    });

    testWidgets('no bookmarks: no marks', (tester) async {
      final o = await _pump(tester);
      await _openPlayer(tester, o);
      expect(find.byKey(const ValueKey('bookmark-marks')), findsNothing);
    });

    testWidgets('a bookmark appears on the bar right after saving', (
      tester,
    ) async {
      final o = await _pump(tester);
      await _openPlayer(tester, o, position: const Duration(minutes: 30));
      await tester.tap(find.byKey(const ValueKey('player-bookmark')));
      await tester.pumpAndSettle();
      final marks = tester.widget<BookmarkMarks>(
        find.byKey(const ValueKey('bookmark-marks')),
      );
      expect(marks.fractions, [0.5]);
    });

    testWidgets('an episode without notes shows the card once it has '
        'bookmarks', (tester) async {
      final o = await _pump(tester, [_bookmark(1, _alpha, 'bare', 60)]);
      o.player.emit(_loaded(Duration.zero, episode: _alpha.episodes.last));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notes-card')), findsOneWidget);
    });
  });

  group('note editor', () {
    testWidgets('keeps up to 1000 characters and refuses more', (tester) async {
      final b = _bookmark(1, _alpha, 'pilot', 5);
      final o = await _pump(tester, [b]);
      await _openPlayer(tester, o);
      await tester.tap(find.byKey(const ValueKey('notes-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bookmark-menu')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkEditNote));
      await tester.pumpAndSettle();
      await tester.enterText(_noteField, 'a' * 1000);
      await tester.enterText(_noteField, '${'a' * 1000}b');
      await tester.tap(find.byKey(const ValueKey('bookmark-note-save')));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, 'a' * 1000);
    });

    testWidgets('a note with a control character is refused as given, with '
        'a message, and nothing is saved', (tester) async {
      final b = _bookmark(1, _alpha, 'pilot', 5, note: 'old');
      final o = await _pump(tester, [b]);
      await _openPlayer(tester, o);
      await tester.tap(find.byKey(const ValueKey('notes-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bookmark-menu')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkEditNote));
      await tester.pumpAndSettle();
      await tester.enterText(_noteField, 'pasted\u007f note');
      expect(
        tester.widget<TextField>(_noteField).controller!.text,
        'pasted\u007f note',
        reason: 'the field keeps what was typed',
      );
      await tester.tap(find.byKey(const ValueKey('bookmark-note-save')));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, 'old');
      expect(find.text(l10n.bookmarkCouldNotSave), findsOneWidget);
      expect(_noteField, findsOneWidget, reason: 'the editor stays open');
    });

    testWidgets('saving an empty field clears the note', (tester) async {
      final b = _bookmark(1, _alpha, 'pilot', 5, note: 'old');
      final o = await _pump(tester, [b]);
      await _openPlayer(tester, o);
      await tester.tap(find.byKey(const ValueKey('notes-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bookmark-menu')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkEditNote));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_noteField).controller!.text,
        'old',
        reason: 'the editor starts with the current note',
      );
      await tester.enterText(_noteField, '');
      await tester.tap(find.byKey(const ValueKey('bookmark-note-save')));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, '');
    });
  });

  group('episode notes sheet', () {
    Future<void> openSheet(WidgetTester tester, _Opened o) async {
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tab-all')));
      await tester.pumpAndSettle();
      await tester.longPress(find.widgetWithText(ListTile, 'Title pilot'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuDetails));
      await tester.pumpAndSettle();
    }

    Finder inSheet(Finder f) =>
        find.descendant(of: find.byType(EpisodeDetailScreen), matching: f);

    testWidgets('lists the bookmarks of this episode by position', (
      tester,
    ) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 125, note: 'later'),
        _bookmark(2, _alpha, 'pilot', 5, note: 'early'),
        _bookmark(3, _alpha, 'bare', 9, note: 'other episode'),
      ]);
      await openSheet(tester, o);
      expect(inSheet(find.text(l10n.bookmarksCount(2))), findsOneWidget);
      final times = [
        for (final t in tester.widgetList<Text>(
          inSheet(find.byKey(const ValueKey('bookmark-time'))),
        ))
          t.data,
      ];
      expect(times, ['0:05', '2:05']);
      expect(inSheet(find.text('early')), findsOneWidget);
      expect(inSheet(find.text('other episode')), findsNothing);
    });

    testWidgets('the section sits above the notes, under the header', (
      tester,
    ) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 5, note: 'early'),
        _bookmark(2, _alpha, 'pilot', 9, note: 'second'),
      ]);
      await openSheet(tester, o);
      final section = tester.getTopLeft(
        find.byKey(const ValueKey('episode-notes-bookmarks')),
      );
      final play = tester.getTopLeft(
        find.byKey(const ValueKey('episode-detail-play')),
      );
      final notes = tester.getTopLeft(
        find.byKey(const ValueKey('episode-notes-text')),
      );
      expect(section.dy, greaterThan(play.dy));
      expect(section.dy, lessThan(notes.dy));
      expect(inSheet(find.text(l10n.bookmarksCount(2))), findsOneWidget);
      expect(inSheet(find.text(l10n.episodeNotes)), findsOneWidget);
    });

    testWidgets('shows three rows and Show all expands in place', (
      tester,
    ) async {
      final o = await _pump(tester, [
        for (var i = 1; i <= 5; i++)
          _bookmark(i, _alpha, 'pilot', i * 10, note: 'note $i'),
      ]);
      await openSheet(tester, o);
      expect(inSheet(find.text(l10n.bookmarksCount(5))), findsOneWidget);
      expect(
        inSheet(find.byKey(const ValueKey('bookmark-time'))),
        findsNWidgets(3),
      );
      expect(inSheet(find.text('note 4')), findsNothing);
      await tester.tap(inSheet(find.text(l10n.bookmarksShowAll)));
      await tester.pumpAndSettle();
      expect(
        inSheet(find.byKey(const ValueKey('bookmark-time'))),
        findsNWidgets(5),
      );
      expect(inSheet(find.text(l10n.bookmarksShowAll)), findsNothing);
      expect(inSheet(find.text(l10n.episodeNotes)), findsOneWidget);
    });

    testWidgets('three bookmarks: no Show all row', (tester) async {
      final o = await _pump(tester, [
        for (var i = 1; i <= 3; i++)
          _bookmark(i, _alpha, 'pilot', i * 10, note: 'note $i'),
      ]);
      await openSheet(tester, o);
      expect(
        inSheet(find.byKey(const ValueKey('bookmark-time'))),
        findsNWidgets(3),
      );
      expect(inSheet(find.text(l10n.bookmarksShowAll)), findsNothing);
    });

    testWidgets('no bookmarks: no section', (tester) async {
      final o = await _pump(tester);
      await openSheet(tester, o);
      expect(inSheet(find.text(l10n.bookmarksTitle)), findsNothing);
      expect(
        find.byKey(const ValueKey('episode-notes-bookmarks')),
        findsNothing,
      );
      expect(inSheet(find.text(l10n.episodeNotes)), findsOneWidget);
    });

    testWidgets('a tap seeks when the episode is loaded', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 125, note: 'here'),
      ]);
      o.player.emit(_loaded(Duration.zero));
      await tester.pumpAndSettle();
      await openSheet(tester, o);
      await tester.tap(inSheet(find.text('here')));
      await tester.pumpAndSettle();
      expect(o.player.seekCalls, [const Duration(minutes: 2, seconds: 5)]);
      expect(o.player.playCalls, isEmpty);
    });

    testWidgets('a tap plays the episode from there otherwise', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 125, note: 'here'),
      ]);
      await openSheet(tester, o);
      await tester.tap(inSheet(find.text('here')));
      await tester.pumpAndSettle();
      expect(o.player.playCalls.single.$2.guid, 'pilot');
      expect(o.player.seekCalls, isEmpty);
      expect(o.states.savePositionCalls.single, (
        _alpha.feedUrl,
        'pilot',
        const Duration(minutes: 2, seconds: 5),
      ));
    });

    testWidgets('a long press offers edit and delete', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 125, note: 'here'),
      ]);
      await openSheet(tester, o);
      await tester.longPress(inSheet(find.text('here')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.bookmarkEditNote), findsOneWidget);
      expect(find.text(l10n.bookmarkDelete), findsOneWidget);
    });

    testWidgets('delete hides it and Undo brings it back', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 125, note: 'here'),
      ]);
      await openSheet(tester, o);
      await tester.tap(inSheet(find.byKey(const ValueKey('bookmark-menu'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkDelete));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current, isEmpty);
      expect(inSheet(find.text('here')), findsNothing);
      expect(inSheet(find.text(l10n.bookmarkDeleted)), findsOneWidget);
      await tester.tap(inSheet(find.text(l10n.bookmarkUndo)));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, 'here');
      expect(inSheet(find.text('here')), findsOneWidget);
      expect(inSheet(find.text(l10n.bookmarkDeleted)), findsNothing);
    });

    testWidgets('the Undo offer goes away by itself', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 125, note: 'here'),
      ]);
      await openSheet(tester, o);
      await tester.tap(inSheet(find.byKey(const ValueKey('bookmark-menu'))));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkDelete));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 7));
      expect(inSheet(find.text(l10n.bookmarkDeleted)), findsNothing);
      expect(o.bookmarks.current, isEmpty);
    });
  });

  group('Bookmarks screen', () {
    testWidgets('Home has a Bookmarks tile that opens it', (tester) async {
      await _pump(tester);
      await _openBookmarksScreen(tester);
      expect(find.byType(BookmarksScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('bookmarks-empty')), findsOneWidget);
      expect(find.text(l10n.bookmarksEmpty), findsOneWidget);
    });

    testWidgets('lists every bookmark newest first with episode and podcast', (
      tester,
    ) async {
      await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 60, note: 'oldest'),
        _bookmark(3, _beta, 'b1', 30, note: 'newest'),
        _bookmark(2, _alpha, 'bare', 90, note: 'middle'),
      ]);
      await _openBookmarksScreen(tester);
      final notes = [
        for (final t in tester.widgetList<Text>(
          find.byKey(const ValueKey('bookmark-note')),
        ))
          t.data,
      ];
      expect(notes, ['newest', 'middle', 'oldest']);
      expect(find.text('Title b1'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Title bare'), findsOneWidget);
      expect(find.text('Alpha'), findsNWidgets(2));
    });

    testWidgets('search looks in the notes', (tester) async {
      await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 60, note: 'Remember the milk'),
        _bookmark(2, _alpha, 'bare', 90, note: 'other'),
      ]);
      await _openBookmarksScreen(tester);
      await tester.enterText(find.byType(TextField), 'MILK');
      await tester.pumpAndSettle();
      expect(find.text('Remember the milk'), findsOneWidget);
      expect(find.text('other'), findsNothing);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text(l10n.bookmarksNoMatches), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text(l10n.bookmarksNoMatches),
          matching: find.byType(NoMatchLine),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a tap plays that episode from that moment', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'bare', 90, note: 'jump'),
      ]);
      await _openBookmarksScreen(tester);
      await tester.tap(find.text('jump'));
      await tester.pumpAndSettle();
      expect(o.player.playCalls.single.$2.guid, 'bare');
      expect(o.states.savePositionCalls.single.$3, const Duration(seconds: 90));
      // The moment plays at once: no detail screen in between.
      expect(find.byType(EpisodeDetailScreen), findsNothing);
    });

    testWidgets('a tap seeks when that episode is the loaded one', (
      tester,
    ) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'pilot', 90, note: 'jump'),
      ]);
      o.player.emit(_loaded(Duration.zero));
      await tester.pumpAndSettle();
      await _openBookmarksScreen(tester);
      await tester.tap(find.text('jump'));
      await tester.pumpAndSettle();
      expect(o.player.seekCalls, [const Duration(seconds: 90)]);
      expect(o.player.playCalls, isEmpty);
    });

    testWidgets('a bookmark of an episode this device lacks cannot play', (
      tester,
    ) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'gone', 90, note: 'orphan'),
      ]);
      await _openBookmarksScreen(tester);
      expect(find.text(l10n.bookmarkUnavailable), findsOneWidget);
      await tester.tap(find.text('orphan'));
      await tester.pumpAndSettle();
      expect(o.player.playCalls, isEmpty);
      expect(o.player.seekCalls, isEmpty);
    });

    testWidgets('edit note changes it', (tester) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'bare', 90, note: 'before'),
      ]);
      await _openBookmarksScreen(tester);
      await tester.tap(find.byKey(const ValueKey('bookmark-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkEditNote));
      await tester.pumpAndSettle();
      await tester.enterText(_noteField, 'after');
      await tester.tap(find.byKey(const ValueKey('bookmark-note-save')));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, 'after');
      expect(find.text('after'), findsOneWidget);
    });

    testWidgets('every way in holds Edit note, Delete and the episode '
        'actions', (tester) async {
      await _pump(tester, [_bookmark(1, _alpha, 'bare', 90, note: 'bye')]);
      await _openBookmarksScreen(tester);
      for (final open in [
        () => tester.longPress(find.text('bye')),
        () => tester.tap(find.text('bye'), buttons: kSecondaryButton),
        () => tester.tap(find.byKey(const ValueKey('bookmark-menu'))),
      ]) {
        await open();
        await tester.pumpAndSettle();
        for (final label in [
          l10n.bookmarkEditNote,
          l10n.bookmarkDelete,
          l10n.episodeDownload,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuPlayNext,
        ]) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a right-click opens the same menu', (tester) async {
      await _pump(tester, [_bookmark(1, _alpha, 'bare', 90, note: 'bye')]);
      await _openBookmarksScreen(tester);
      await tester.tap(find.text('bye'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text(l10n.bookmarkEditNote), findsOneWidget);
      expect(find.text(l10n.bookmarkDelete), findsOneWidget);
    });

    testWidgets('delete shows Undo, which brings the bookmark back', (
      tester,
    ) async {
      final o = await _pump(tester, [
        _bookmark(1, _alpha, 'bare', 90, note: 'bye'),
      ]);
      await _openBookmarksScreen(tester);
      await tester.longPress(find.text('bye'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.bookmarkDelete));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current, isEmpty);
      expect(find.text(l10n.bookmarkDeleted), findsOneWidget);
      await tester.tap(find.text(l10n.bookmarkUndo));
      await tester.pumpAndSettle();
      expect(o.bookmarks.current.single.note, 'bye');
      expect(find.text('bye'), findsOneWidget);
    });
  });

  test('every bookmark string has a translation that differs from English', () {
    for (final locale in ['es', 'ca']) {
      final t = lookupAppLocalizations(Locale(locale));
      expect(t.bookmarksTitle, isNot(l10n.bookmarksTitle));
      expect(t.bookmarkAdd, isNot(l10n.bookmarkAdd));
      expect(t.bookmarkSaved('1:00'), contains('1:00'));
      expect(t.bookmarkAddNote, isNot(l10n.bookmarkAddNote));
      expect(t.bookmarksEmpty, isNot(l10n.bookmarksEmpty));
      expect(t.bookmarksSearchHint, isNot(l10n.bookmarksSearchHint));
    }
  });
}
