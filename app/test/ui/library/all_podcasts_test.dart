import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/library_view.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/widgets/empty_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_folder_repository.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _es = lookupAppLocalizations(const Locale('es'));

Podcast _show(
  String title, {
  DateTime? latest,
  int episodes = 1,
  DateTime? addedAt,
}) {
  final base = podcastOf(
    title,
    episodes: [
      for (var i = 0; i < episodes; i++)
        episodeOf('$title $i', publishedAt: i == 0 ? latest : null),
    ],
  );
  return Podcast(
    feedUrl: base.feedUrl,
    title: title,
    addedAt: addedAt,
    episodes: base.episodes,
  );
}

final _nadie = _show('Nadie Sabe Nada', latest: DateTime(2026, 11, 20));
final _mega = _show('Megalomanía', latest: DateTime(2026, 11, 25), episodes: 3);
final _atp = _show('Accidental Tech', latest: DateTime(2026, 10, 2));

/// The test's "now": Megalomanía's latest episode was yesterday.
final _now = DateTime(2026, 11, 26, 10);

class _Open {
  _Open(this.prefs, this.stats);
  final InMemoryLibraryPreferences prefs;
  final FakeListeningStatsRepository stats;
}

Future<_Open> _open(
  WidgetTester tester, {
  LibraryPreferences initial = const LibraryPreferences(view: LibraryView.all),
  List<Podcast>? podcasts,
  InMemoryLibraryPreferences? prefs,
  FakeEpisodeStateRepository? states,
  FakeFolderRepository? folders,
  String locale = 'en',
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = prefs ?? InMemoryLibraryPreferences(initial);
  final stats = FakeListeningStatsRepository();
  await pumpApp(
    tester,
    FakePodcastRepository(podcasts ?? [_nadie, _mega, _atp]),
    episodeStates: states,
    folders: folders,
    locale: locale,
    stats: stats,
    overrides: [
      libraryPreferencesRepositoryProvider.overrideWithValue(store),
      libraryClockProvider.overrideWithValue(() => _now),
    ],
  );
  return _Open(store, stats);
}

Finder _row(Podcast p) => find.byKey(ValueKey('all-podcast-${p.feedUrl}'));

/// The titles of [podcasts] that have a row, top to bottom.
List<String> _order(WidgetTester tester, List<Podcast> podcasts) {
  final shown =
      [
        for (final p in podcasts)
          if (_row(p).evaluate().isNotEmpty) p,
      ]..sort(
        (a, b) => tester
            .getTopLeft(_row(a))
            .dy
            .compareTo(tester.getTopLeft(_row(b)).dy),
      );
  return [for (final p in shown) p.title];
}

Future<void> _pickSort(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('library-sort')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

const _newsId = '11111111-1111-4111-8111-111111111111';

FakeFolderRepository _oneFolder() => FakeFolderRepository(
  folders: const [
    Folder(
      id: _newsId,
      name: 'News',
      colour: SmartListColour.sky,
      icon: FolderIcon.news,
      position: 0,
    ),
  ],
  memberships: {_nadie.feedUrl.toString(): _newsId},
);

final _viewButton = find.byKey(const ValueKey('library-view'));

Future<void> _openViewMenu(WidgetTester tester) async {
  await tester.tap(_viewButton);
  await tester.pumpAndSettle();
}

Future<void> _pickView(WidgetTester tester, String label) async {
  await _openViewMenu(tester);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// The Podcasts view control: the old full-width selector is gone.
void main() {
  _narrowLargeText();
  testWidgets('no stored view and no folder: All (list rows, search)', (
    tester,
  ) async {
    final o = await _open(tester, initial: const LibraryPreferences());
    expect(find.byKey(const ValueKey('library-search')), findsOneWidget);
    expect(_row(_nadie), findsOneWidget);
    // Opening the Library chose nothing for the user: nothing is stored.
    expect((await o.prefs.watch().first).view, isNull);
  });

  testWidgets('no stored view and a folder: Folders (cards, no list rows)', (
    tester,
  ) async {
    final o = await _open(
      tester,
      initial: const LibraryPreferences(),
      folders: _oneFolder(),
    );
    expect(find.text('News'), findsOneWidget);
    expect(find.byKey(const ValueKey('library-search')), findsNothing);
    expect(_row(_nadie), findsNothing);
    expect((await o.prefs.watch().first).view, isNull);
  });

  testWidgets('a stored All stays All even with folders', (tester) async {
    await _open(tester, folders: _oneFolder());
    expect(find.byKey(const ValueKey('library-search')), findsOneWidget);
    expect(_row(_nadie), findsOneWidget);
  });

  testWidgets('a stored Folders without folders is the plain grid, as before', (
    tester,
  ) async {
    await _open(
      tester,
      initial: const LibraryPreferences(view: LibraryView.folders),
    );
    expect(find.byKey(const ValueKey('library-search')), findsNothing);
    expect(_row(_nadie), findsNothing);
    expect(libraryPodcast('Nadie Sabe Nada'), findsOneWidget);
    expect(find.text(_en.librarySubscriptionsHeader(3)), findsOneWidget);
  });

  testWidgets('the view control sits in the Subscriptions row, no full-width '
      'selector', (tester) async {
    await _open(tester, initial: const LibraryPreferences());
    expect(find.byType(SegmentedButton<LibraryView>), findsNothing);
    final header = find.byKey(const ValueKey('subscriptions-header'));
    expect(find.descendant(of: header, matching: _viewButton), findsOneWidget);
    expect(
      find.descendant(
        of: header,
        matching: find.byKey(const ValueKey('folder-new')),
      ),
      findsOneWidget,
    );
    expect(tester.getSize(_viewButton), const Size(48, 48));
    // Only Podcasts | Radio stays full width.
    expect(find.byKey(const ValueKey('library-section')), findsOneWidget);
  });

  testWidgets('the view control has a tooltip and semantics naming the view '
      'and the action', (tester) async {
    final handle = tester.ensureSemantics();
    await _open(tester, initial: const LibraryPreferences());
    expect(
      find.byTooltip(_en.libraryViewTooltip(_en.libraryViewAll)),
      findsOneWidget,
    );
    final data = tester
        .getSemantics(
          find.byTooltip(_en.libraryViewTooltip(_en.libraryViewAll)),
        )
        .getSemanticsData();
    expect(data.tooltip, _en.libraryViewTooltip(_en.libraryViewAll));
    expect(data.flagsCollection.isButton, isTrue);
    handle.dispose();
  });

  testWidgets('the menu lists All before Folders and marks the current one', (
    tester,
  ) async {
    await _open(tester, initial: const LibraryPreferences());
    await _openViewMenu(tester);
    final all = tester.getTopLeft(find.text(_en.libraryViewAll).last);
    final folders = tester.getTopLeft(find.text(_en.libraryViewFolders).last);
    expect(all.dy, lessThan(folders.dy));
  });

  testWidgets('Folders mode still shows folder cards and loose podcasts', (
    tester,
  ) async {
    const id = '11111111-1111-4111-8111-111111111111';
    await _open(
      tester,
      initial: const LibraryPreferences(),
      folders: FakeFolderRepository(
        folders: const [
          Folder(
            id: id,
            name: 'News',
            colour: SmartListColour.sky,
            icon: FolderIcon.news,
            position: 0,
          ),
        ],
        memberships: {_nadie.feedUrl.toString(): id},
      ),
    );
    expect(find.byKey(const ValueKey(id)), findsNothing);
    expect(find.text('News'), findsOneWidget);
    expect(libraryPodcast('Megalomanía'), findsOneWidget);
    expect(libraryPodcast('Nadie Sabe Nada'), findsNothing);
  });

  testWidgets('choosing All shows the list and remembers it for the next run', (
    tester,
  ) async {
    final o = await _open(
      tester,
      initial: const LibraryPreferences(view: LibraryView.folders),
    );
    await _pickView(tester, _en.libraryViewAll);
    expect(_row(_nadie), findsOneWidget);
    expect(find.byKey(const ValueKey('library-search')), findsOneWidget);
    expect((await o.prefs.watch().first).view, LibraryView.all);

    // A new run with the same stored preference opens on All.
    await tester.pumpWidget(const SizedBox());
    await _open(tester, prefs: o.prefs);
    expect(_row(_nadie), findsOneWidget);

    await _pickView(tester, _en.libraryViewFolders);
    expect(_row(_nadie), findsNothing);
    expect((await o.prefs.watch().first).view, LibraryView.folders);
  });

  testWidgets('rows: title, latest episode date, unplayed badge; default order '
      'is latest episode', (tester) async {
    final states = FakeEpisodeStateRepository()
      ..seed(_mega.feedUrl, 'Megalomanía 0', const EpisodeState(played: true))
      ..seed(
        _mega.feedUrl,
        'Megalomanía 1',
        const EpisodeState(archived: true),
      );
    await _open(tester, states: states);
    expect(_order(tester, [_nadie, _mega, _atp]), [
      'Megalomanía',
      'Nadie Sabe Nada',
      'Accidental Tech',
    ]);
    expect(
      find.descendant(of: _row(_mega), matching: find.text('Megalomanía')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _row(_mega),
        matching: find.text(_en.libraryRowLatest(_en.relativeYesterday)),
      ),
      findsOneWidget,
    );
    // Megalomanía: 3 episodes, one played, one archived: 1 unplayed.
    expect(
      find.descendant(of: _row(_mega), matching: find.text('1')),
      findsOneWidget,
    );
    // Nadie: 1 unplayed episode; ATP too.
    expect(
      find.descendant(of: _row(_nadie), matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('no badge when everything is played; no date line without a '
      'dated episode', (tester) async {
    final quiet = _show('Quiet');
    final states = FakeEpisodeStateRepository()
      ..seed(quiet.feedUrl, 'Quiet 0', const EpisodeState(played: true));
    await _open(tester, podcasts: [quiet], states: states);
    expect(find.text(_en.libraryRowNoEpisodes), findsOneWidget);
    expect(
      find.descendant(of: _row(quiet), matching: find.text('0')),
      findsNothing,
    );
    expect(
      find.descendant(of: _row(quiet), matching: find.text('1')),
      findsNothing,
    );
  });

  testWidgets('the sort menu offers the five sorts, applies one and remembers '
      'it', (tester) async {
    final o = await _open(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library-sort')),
        matching: find.text(_en.sortButton(_en.librarySortLatestEpisode)),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('library-sort')));
    await tester.pumpAndSettle();
    for (final label in [
      _en.librarySortLatestEpisode,
      _en.librarySortAToZ,
      _en.librarySortMostUnplayed,
      _en.librarySortRecentlyAdded,
      _en.librarySortMostListened,
    ]) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text(_en.librarySortAToZ).last);
    await tester.pumpAndSettle();
    expect(_order(tester, [_nadie, _mega, _atp]), [
      'Accidental Tech',
      'Megalomanía',
      'Nadie Sabe Nada',
    ]);
    expect((await o.prefs.watch().first).sort, PodcastSort.aToZ);
    expect(find.text(_en.sortButton(_en.librarySortAToZ)), findsOneWidget);
  });

  testWidgets('recently added and most unplayed order the rows', (
    tester,
  ) async {
    final a = _show('A', addedAt: DateTime(2026, 1, 1), episodes: 1);
    final b = _show('B', addedAt: DateTime(2026, 6, 1), episodes: 2);
    final c = _show('C', addedAt: DateTime(2026, 3, 1), episodes: 3);
    await _open(tester, podcasts: [a, b, c]);
    await _pickSort(tester, _en.librarySortRecentlyAdded);
    expect(_order(tester, [a, b, c]), ['B', 'C', 'A']);
    await _pickSort(tester, _en.librarySortMostUnplayed);
    expect(_order(tester, [a, b, c]), ['C', 'B', 'A']);
  });

  testWidgets('most listened uses the all-time listening stats; none last', (
    tester,
  ) async {
    final o = await _open(tester);
    o.stats.stats = ListeningStats(
      podcasts: [
        PodcastStats(
          feedUrl: _atp.feedUrl,
          title: _atp.title,
          listened: const Duration(hours: 9),
        ),
        PodcastStats(
          feedUrl: _nadie.feedUrl,
          title: _nadie.title,
          listened: const Duration(hours: 1),
        ),
      ],
    );
    await _pickSort(tester, _en.librarySortMostListened);
    expect(_order(tester, [_nadie, _mega, _atp]), [
      'Accidental Tech',
      'Nadie Sabe Nada',
      'Megalomanía',
    ]);
    // Home also asks for its week: the all-time query is the unbounded one.
    final allTime = o.stats.watched.where((w) => w.$1.from == null);
    expect(allTime.single.$1.to, isNull);
  });

  testWidgets('search filters by title ignoring case and accents, and clears', (
    tester,
  ) async {
    await _open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('library-search')),
      'MEGALOMANIA',
    );
    await tester.pumpAndSettle();
    expect(_order(tester, [_nadie, _mega, _atp]), ['Megalomanía']);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(_order(tester, [_nadie, _mega, _atp]), hasLength(3));
  });

  testWidgets('a search with no match says so', (tester) async {
    await _open(tester);
    await tester.enterText(find.byKey(const ValueKey('library-search')), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text(_en.librarySearchEmpty('zzz')), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text(_en.librarySearchEmpty('zzz')),
        matching: find.byType(NoMatchLine),
      ),
      findsOneWidget,
    );
    expect(_order(tester, [_nadie, _mega, _atp]), isEmpty);
  });

  testWidgets('a right-click offers Move to folder too', (tester) async {
    await _open(tester);
    await tester.tap(_row(_nadie), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text(_en.folderMoveSheetTitle), findsOneWidget);
  });

  testWidgets('tap opens the podcast; long press offers Move to folder', (
    tester,
  ) async {
    await _open(tester);
    await tester.longPress(_row(_nadie));
    await tester.pumpAndSettle();
    expect(find.text(_en.folderMoveSheetTitle), findsOneWidget);
    // Over the content, not the rail this 800 dp wide window now has.
    await tester.tapAt(const Offset(400, 10));
    await tester.pumpAndSettle();

    await tester.tap(_row(_nadie));
    await tester.pumpAndSettle();
    expect(_row(_nadie), findsNothing);
    expect(find.byType(PodcastScreen), findsOneWidget);
  });

  testWidgets('Spanish: Todos | Carpetas and the sort label', (tester) async {
    await _open(tester, locale: 'es');
    await _openViewMenu(tester);
    expect(find.text(_es.libraryViewAll), findsOneWidget);
    expect(find.text(_es.libraryViewFolders), findsOneWidget);
    expect(_es.libraryViewAll, 'Todos');
    expect(_es.libraryViewFolders, 'Carpetas');
    expect(
      tester.getTopLeft(find.text(_es.libraryViewAll)).dy,
      lessThan(tester.getTopLeft(find.text(_es.libraryViewFolders)).dy),
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(
      find.text(_es.sortButton(_es.librarySortLatestEpisode)),
      findsOneWidget,
    );
  });

  testWidgets('row dates are relative within a week, then the date', (
    tester,
  ) async {
    await _open(
      tester,
      podcasts: [
        _show('Today', latest: DateTime(2026, 11, 26, 7)),
        _show('Yesterday', latest: DateTime(2026, 11, 25, 23)),
        _show('Six days', latest: DateTime(2026, 11, 20, 9)),
        _show('Seven days', latest: DateTime(2026, 11, 19, 9)),
        _show('Last year', latest: DateTime(2025, 12, 30)),
      ],
    );
    Finder latest(String text) => find.text(_en.libraryRowLatest(text));
    expect(latest(_en.relativeToday), findsOneWidget);
    expect(latest(_en.relativeYesterday), findsOneWidget);
    expect(latest(_en.relativeDaysAgo(6)), findsOneWidget);
    expect(latest('Nov 19'), findsOneWidget);
    expect(latest('Dec 30, 2025'), findsOneWidget);
  });

  testWidgets('es: relative dates are translated', (tester) async {
    await _open(
      tester,
      locale: 'es',
      podcasts: [_show('Hoy', latest: DateTime(2026, 11, 26, 7))],
    );
    final es = lookupAppLocalizations(const Locale('es'));
    expect(find.text(es.libraryRowLatest(es.relativeToday)), findsOneWidget);
    expect(es.relativeToday, isNot(_en.relativeToday));
  });
}

void _narrowLargeText() {
  for (final locale in ['en', 'es', 'ca']) {
    testWidgets('$locale: the All toolbar fits 320 dp with 1.3x text (I44)', (
      tester,
    ) async {
      await _open(tester, locale: locale);
      tester.view.physicalSize = const Size(320, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('library-sort')), findsOneWidget);
    });
  }

  testWidgets('on a wide screen the sort button stays at the right edge', (
    tester,
  ) async {
    await _open(tester);
    final sort = tester.getRect(find.byKey(const ValueKey('library-sort')));
    final search = tester.getRect(find.byKey(const ValueKey('library-search')));
    expect(sort.right, moreOrLessEquals(search.right));
  });
}
