import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/theme/bhc_folder_icons.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_folder_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../../support/pump_app.dart';

final _en = lookupAppLocalizations(const Locale('en'));

/// The Subscriptions header row (title, view button, New folder).
final _foldersHeader = find.byKey(const ValueKey('subscriptions-header'));

const _idNews = '11111111-1111-4111-8111-111111111111';
const _idFun = '22222222-2222-4222-8222-222222222222';

Episode _fresh(String title, {int hoursAgo = 2}) => episodeOf(
  title,
  duration: const Duration(minutes: 30),
  publishedAt: DateTime.now().subtract(Duration(hours: hoursAgo)),
);

final _alpha = podcastOf(
  'Alpha',
  episodes: [_fresh('A1', hoursAgo: 5), _fresh('A2', hoursAgo: 2)],
);
final _bravo = podcastOf('Bravo', episodes: [_fresh('B1')]);
final _charlie = podcastOf('Charlie', episodes: [_fresh('C1')]);
final _delta = podcastOf('Delta', episodes: [_fresh('D1')]);

Folder _folder(
  String id,
  String name, {
  int position = 0,
  SmartListColour colour = SmartListColour.sky,
  FolderIcon icon = FolderIcon.news,
}) =>
    Folder(id: id, name: name, colour: colour, icon: icon, position: position);

class _Setup {
  _Setup(this.folders, this.queue, this.states);
  final FakeFolderRepository folders;
  final FakeQueueRepository queue;
  final FakeEpisodeStateRepository states;
}

Future<_Setup> _open(
  WidgetTester tester, {
  List<Folder> folders = const [],
  Map<String, String?> members = const {},
  List<Podcast>? podcasts,
  String locale = 'en',
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = FakeFolderRepository(folders: folders, memberships: members);
  final queue = FakeQueueRepository();
  final states = FakeEpisodeStateRepository();
  await pumpApp(
    tester,
    FakePodcastRepository(podcasts ?? [_alpha, _bravo, _charlie, _delta]),
    folders: repo,
    queue: queue,
    episodeStates: states,
    locale: locale,
    overrides: overrides,
  );
  return _Setup(repo, queue, states);
}

Map<String, String?> _filed(Map<Podcast, String> m) => {
  for (final e in m.entries) e.key.feedUrl.toString(): e.value,
};

Finder _card(String id) => find.byKey(ValueKey('folder-$id'));

Future<void> _openFolder(WidgetTester tester, String id) async {
  await tester.tap(_card(id));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('folder-name')), text);
  await tester.pump();
}

Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(find.byKey(const ValueKey('folder-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  group('the library', () {
    testWidgets('without folders it is as before, plus a New folder action', (
      tester,
    ) async {
      await _open(tester);
      expect(find.text(_en.librarySubscriptionsHeader(4)), findsOneWidget);
      expect(_foldersHeader, findsOneWidget);
      expect(find.byKey(const ValueKey('folder-new')), findsOneWidget);
      for (final t in ['Alpha', 'Bravo', 'Charlie', 'Delta']) {
        expect(libraryPodcast(t), findsOneWidget);
      }
    });

    testWidgets('folders come first, then the podcasts in none', (
      tester,
    ) async {
      await _open(
        tester,
        folders: [_folder(_idNews, 'News')],
        members: _filed({_alpha: _idNews, _bravo: _idNews}),
      );
      expect(_foldersHeader, findsOneWidget);
      expect(
        find.descendant(
          of: _foldersHeader,
          matching: find.byTooltip(_en.folderNew),
        ),
        findsOneWidget,
      );
      expect(find.text(_en.foldersLooseHeader(2)), findsOneWidget);
      expect(find.text(_en.librarySubscriptionsHeader(4)), findsOneWidget);
      // Only the loose podcasts are in the grid below the folders.
      expect(libraryPodcast('Alpha'), findsNothing);
      expect(libraryPodcast('Bravo'), findsNothing);
      expect(libraryPodcast('Charlie'), findsOneWidget);
      expect(libraryPodcast('Delta'), findsOneWidget);
      expect(
        tester.getTopLeft(_card(_idNews)).dy,
        lessThan(tester.getTopLeft(libraryPodcast('Charlie')).dy),
      );
      expect(
        tester.getTopLeft(_foldersHeader).dy,
        lessThan(tester.getTopLeft(_card(_idNews)).dy),
      );
    });

    testWidgets('a folder card: name, count, new episodes, colour and icon, '
        'a 4-cover mosaic', (tester) async {
      await _open(
        tester,
        folders: [
          _folder(
            _idNews,
            'News',
            colour: SmartListColour.rose,
            icon: FolderIcon.tech,
          ),
        ],
        members: _filed({_alpha: _idNews, _bravo: _idNews, _charlie: _idNews}),
      );
      final card = _card(_idNews);
      expect(
        find.descendant(of: card, matching: find.text('News')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.text(_en.folderPodcastCount(3)),
        ),
        findsOneWidget,
      );
      // Alpha has 2 new episodes, Bravo 1, Charlie 1.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('folder-new-$_idNews')))
            .data,
        _en.folderNewEpisodes(4),
      );
      expect(
        find.descendant(
          of: card,
          matching: find.byIcon(BhcFolderIcons.icon(FolderIcon.tech)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.byType(CoverImage)),
        findsNWidgets(3),
      );
    });

    testWidgets('the mosaic shows at most four covers; an empty folder none, '
        'and no new badge when nothing is new', (tester) async {
      final five = [
        for (final n in ['E1', 'E2', 'E3', 'E4', 'E5']) podcastOf(n),
      ];
      await _open(
        tester,
        folders: [
          _folder(_idNews, 'Many'),
          _folder(_idFun, 'Empty', position: 1),
        ],
        members: _filed({for (final p in five) p: _idNews}),
        podcasts: five,
      );
      expect(
        find.descendant(of: _card(_idNews), matching: find.byType(CoverImage)),
        findsNWidgets(4),
      );
      expect(
        find.descendant(of: _card(_idFun), matching: find.byType(CoverImage)),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('folder-new-$_idNews')), findsNothing);
      expect(
        find.descendant(
          of: _card(_idFun),
          matching: find.text(_en.folderPodcastCount(0)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a membership in a folder that is gone is a loose podcast', (
      tester,
    ) async {
      await _open(
        tester,
        folders: [_folder(_idNews, 'News')],
        members: _filed({_alpha: _idFun}),
      );
      expect(libraryPodcast('Alpha'), findsOneWidget);
      expect(find.text(_en.foldersLooseHeader(4)), findsOneWidget);
    });

    testWidgets('New folder asks for a name and creates the folder', (
      tester,
    ) async {
      final setup = await _open(tester);
      await tester.tap(find.byKey(const ValueKey('folder-new')));
      await tester.pumpAndSettle();
      expect(find.text(_en.folderNameLabel), findsOneWidget);
      await _type(tester, '  Daily ');
      await tester.tap(find.text(_en.folderCreate));
      await tester.pumpAndSettle();
      expect(setup.folders.current.single.name, 'Daily');
      expect(find.text('Daily'), findsOneWidget);
      expect(_foldersHeader, findsOneWidget);
    });

    testWidgets('the name field takes at most 40 characters and an empty '
        'name creates nothing', (tester) async {
      final setup = await _open(tester);
      await tester.tap(find.byKey(const ValueKey('folder-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.folderCreate));
      await tester.pumpAndSettle();
      expect(setup.folders.current, isEmpty);
      await _type(tester, 'x' * 60);
      await tester.tap(find.text(_en.folderCreate));
      await tester.pumpAndSettle();
      expect(setup.folders.current.single.name, 'x' * 40);
    });
  });

  group('the folder screen', () {
    Future<_Setup> openNews(WidgetTester tester) async {
      final setup = await _open(
        tester,
        folders: [
          _folder(_idNews, 'News'),
          _folder(_idFun, 'Fun', position: 1),
        ],
        members: _filed({_alpha: _idNews, _bravo: _idNews}),
      );
      await _openFolder(tester, _idNews);
      return setup;
    }

    testWidgets('lists the podcasts of the folder like the library and opens '
        'one', (tester) async {
      await openNews(tester);
      expect(find.text('News'), findsWidgets);
      expect(libraryPodcast('Alpha'), findsOneWidget);
      expect(libraryPodcast('Bravo'), findsOneWidget);
      expect(libraryPodcast('Charlie'), findsNothing);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('A1'), findsWidgets);
    });

    testWidgets('an open folder drops the expired new-episode dot', (
      tester,
    ) async {
      // Newest published 18 Nov 00:00: 6 d 23 h 59 min old before midnight
      // (new, window is 7 days), a minute over it after.
      final weekly = podcastOf(
        'Weekly',
        episodes: [episodeOf('W1', publishedAt: DateTime(2026, 11, 18))],
      );
      var clock = DateTime(2026, 11, 24, 23, 59);
      await _open(
        tester,
        podcasts: [weekly],
        folders: [_folder(_idNews, 'News')],
        members: _filed({weekly: _idNews}),
        overrides: [
          homeClockProvider.overrideWithValue(() => clock),
          libraryClockProvider.overrideWithValue(() => clock),
        ],
      );
      await _openFolder(tester, _idNews);
      final dot = find.byKey(const ValueKey('new-episode-dot'));
      expect(dot, findsOneWidget);

      clock = DateTime(2026, 11, 25, 0, 1);
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();

      expect(dot, findsNothing);
    });

    testWidgets('an empty folder says how to fill it', (tester) async {
      await _open(tester, folders: [_folder(_idNews, 'News')]);
      await _openFolder(tester, _idNews);
      expect(find.text(_en.folderEmpty), findsOneWidget);
    });

    testWidgets('Play new queues the unplayed episodes, newest first per '
        'podcast, skipping the queued, and says how many', (tester) async {
      final setup = await openNews(tester);
      await setup.queue.addLast(_bravo, _bravo.episodes.first);
      setup.states.seed(_alpha.feedUrl, 'A1', const EpisodeState(played: true));
      await tester.tap(find.byKey(const ValueKey('folder-play-new')));
      await tester.pumpAndSettle();
      expect(
        [for (final e in setup.queue.current) e.episode.guid],
        ['B1', 'A2'],
      );
      expect(find.text(_en.folderPlayNewAdded(1)), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
          .clearSnackBars();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('folder-play-new')));
      await tester.pumpAndSettle();
      expect(find.text(_en.folderPlayNewAdded(0)), findsOneWidget);
      expect(setup.queue.current, hasLength(2));
    });

    testWidgets('Play new counts several episodes with the plural', (
      tester,
    ) async {
      final setup = await openNews(tester);
      await tester.tap(find.byKey(const ValueKey('folder-play-new')));
      await tester.pumpAndSettle();
      expect(
        [for (final e in setup.queue.current) e.episode.guid],
        ['A2', 'A1', 'B1'],
      );
      expect(find.text(_en.folderPlayNewAdded(3)), findsOneWidget);
    });

    testWidgets('Rename changes the name', (tester) async {
      final setup = await openNews(tester);
      await _menu(tester, _en.folderRename);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('folder-name')))
            .controller!
            .text,
        'News',
      );
      await _type(tester, 'Headlines');
      await tester.tap(find.text(_en.folderSave));
      await tester.pumpAndSettle();
      expect(setup.folders.current.first.name, 'Headlines');
      expect(find.text('Headlines'), findsWidgets);
    });

    testWidgets('Colour and Icon pick from the tokens', (tester) async {
      final setup = await openNews(tester);
      await _menu(tester, _en.folderColour);
      await tester.tap(find.byKey(const ValueKey('folder-colour-violet')));
      await tester.pumpAndSettle();
      expect(setup.folders.current.first.colour, SmartListColour.violet);
      await _menu(tester, _en.folderIcon);
      await tester.tap(find.byKey(const ValueKey('folder-icon-music')));
      await tester.pumpAndSettle();
      expect(setup.folders.current.first.icon, FolderIcon.music);
      expect(setup.folders.writes, ['update', 'update']);
    });

    testWidgets('Move later and Move earlier reorder the folders', (
      tester,
    ) async {
      final setup = await openNews(tester);
      await _menu(tester, _en.folderMoveLater);
      expect([for (final f in setup.folders.current) f.id], [_idFun, _idNews]);
      await _menu(tester, _en.folderMoveEarlier);
      expect([for (final f in setup.folders.current) f.id], [_idNews, _idFun]);
    });

    testWidgets('the first folder cannot move earlier, the last not later', (
      tester,
    ) async {
      await openNews(tester);
      await tester.tap(find.byKey(const ValueKey('folder-menu')));
      await tester.pumpAndSettle();
      PopupMenuItem<dynamic> item(String label) =>
          tester.widget<PopupMenuItem<dynamic>>(
            find.ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
            ),
          );
      expect(item(_en.folderMoveEarlier).enabled, isFalse);
      expect(item(_en.folderMoveLater).enabled, isTrue);
    });

    testWidgets('Delete asks first; confirming releases the podcasts', (
      tester,
    ) async {
      final setup = await openNews(tester);
      await _menu(tester, _en.folderDelete);
      expect(find.text(_en.folderDeleteTitle), findsOneWidget);
      expect(find.text(_en.folderDeleteBody), findsOneWidget);
      await tester.tap(find.text(_en.dialogCancel));
      await tester.pumpAndSettle();
      expect(setup.folders.current, hasLength(2));
      await _menu(tester, _en.folderDelete);
      await tester.tap(find.text(_en.folderDeleteConfirm));
      await tester.pumpAndSettle();
      expect([for (final f in setup.folders.current) f.id], [_idFun]);
      expect(setup.folders.memberships, isEmpty);
      // Back on the library, the podcasts are loose.
      expect(libraryPodcast('Alpha'), findsOneWidget);
      expect(find.text(_en.foldersLooseHeader(4)), findsOneWidget);
    });
  });

  group('moving podcasts', () {
    testWidgets('the podcast menu opens the sheet: the folders, New folder, '
        'and Remove from folder only when in one', (tester) async {
      final setup = await _open(
        tester,
        folders: [
          _folder(_idNews, 'News'),
          _folder(_idFun, 'Fun', position: 1),
        ],
        members: _filed({_alpha: _idNews}),
      );
      await tester.tap(libraryPodcast('Charlie'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(_en.moreOptions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.folderMoveTo));
      await tester.pumpAndSettle();
      expect(find.text(_en.folderMoveSheetTitle), findsOneWidget);
      expect(
        find.byKey(const ValueKey('move-folder-$_idNews')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('move-folder-$_idFun')), findsOneWidget);
      expect(find.byKey(const ValueKey('move-new-folder')), findsOneWidget);
      expect(find.byKey(const ValueKey('move-remove')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('move-folder-$_idFun')));
      await tester.pumpAndSettle();
      expect(setup.folders.memberships[_charlie.feedUrl.toString()], _idFun);
      expect(find.text(_en.folderMovedTo('Fun')), findsOneWidget);
    });

    testWidgets('a right-click on a library podcast opens the same sheet', (
      tester,
    ) async {
      await _open(tester);
      await tester.tap(libraryPodcast('Delta'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('move-new-folder')), findsOneWidget);
    });

    testWidgets('a long press on a library podcast opens the same sheet and '
        'Remove from folder makes it loose', (tester) async {
      final setup = await _open(
        tester,
        folders: [_folder(_idNews, 'News')],
        members: _filed({_alpha: _idNews}),
      );
      await _openFolder(tester, _idNews);
      await tester.longPress(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('move-remove')), findsOneWidget);
      // The folder the podcast is in is marked as the current one.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('move-folder-$_idNews')),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('move-remove')));
      await tester.pumpAndSettle();
      expect(setup.folders.memberships, isEmpty);
      expect(find.text(_en.folderRemoved), findsOneWidget);
    });

    testWidgets('New folder in the sheet creates the folder and moves the '
        'podcast into it', (tester) async {
      final setup = await _open(tester);
      await tester.longPress(libraryPodcast('Delta'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('move-new-folder')));
      await tester.pumpAndSettle();
      await _type(tester, 'Misc');
      await tester.tap(find.text(_en.folderCreate));
      await tester.pumpAndSettle();
      final folder = setup.folders.current.single;
      expect(folder.name, 'Misc');
      expect(setup.folders.memberships, {_delta.feedUrl.toString(): folder.id});
      expect(libraryPodcast('Delta'), findsNothing);
    });
  });

  testWidgets('the library has no multi-select, so folders have none either', (
    tester,
  ) async {
    await _open(tester, folders: [_folder(_idNews, 'News')]);
    expect(find.byTooltip(_en.episodeSelect), findsNothing);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('the folder strings are translated ($locale)', (tester) async {
      final l = lookupAppLocalizations(Locale(locale));
      await _open(
        tester,
        folders: [_folder(_idNews, 'News')],
        members: _filed({_alpha: _idNews}),
        locale: locale,
      );
      expect(_foldersHeader, findsOneWidget);
      expect(find.text(l.folderPodcastCount(1)), findsOneWidget);
      expect(find.text(l.folderNewEpisodes(2)), findsOneWidget);
      expect(l.folderPlayNewAdded(2), isNot(_en.folderPlayNewAdded(2)));
      expect(l.folderMoveTo, isNot(_en.folderMoveTo));
    });
  }
}
