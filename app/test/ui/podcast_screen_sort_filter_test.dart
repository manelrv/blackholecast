import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final _alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('a-new', publishedAt: DateTime.utc(2026, 11, 22)),
    episodeOf('a-done', publishedAt: DateTime.utc(2026, 11, 20)),
    episodeOf('a-old', publishedAt: DateTime.utc(2026, 11, 18)),
    episodeOf('a-gone', publishedAt: DateTime.utc(2026, 11, 16)),
  ],
);

final _bravo = podcastOf(
  'Bravo',
  episodes: [
    episodeOf('b-new', publishedAt: DateTime.utc(2026, 11, 22)),
    episodeOf('b-done', publishedAt: DateTime.utc(2026, 11, 20)),
    episodeOf('b-old', publishedAt: DateTime.utc(2026, 11, 18)),
    episodeOf('b-gone', publishedAt: DateTime.utc(2026, 11, 16)),
  ],
);

final _serial = podcastOf(
  'Serial',
  type: PodcastType.serial,
  episodes: [
    episodeOf('s-1', publishedAt: DateTime.utc(2026, 11, 10)),
    episodeOf('s-2', publishedAt: DateTime.utc(2026, 11, 12)),
  ],
);

FakeEpisodeStateRepository _states() {
  final s = FakeEpisodeStateRepository();
  for (final p in [_alpha, _bravo]) {
    final prefix = p.title[0].toLowerCase();
    s.seed(
      p.feedUrl,
      '$prefix-done',
      EpisodeState(played: true, playedAt: DateTime.utc(2026, 11, 21)),
    );
    s.seed(p.feedUrl, '$prefix-gone', const EpisodeState(archived: true));
  }
  return s;
}

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ListTile>(find.byType(ListTile))
    .map((t) => (t.title! as Text).data!)
    .toList();

Future<void> _pump(
  WidgetTester tester,
  InMemoryScreenPreferences store, {
  List<Podcast>? podcasts,
}) => pumpApp(
  tester,
  FakePodcastRepository(podcasts ?? [_alpha, _bravo]),
  episodeStates: _states(),
  overrides: <Override>[
    screenPreferencesRepositoryProvider.overrideWithValue(store),
  ],
);

Future<void> _openPodcast(WidgetTester tester, String title) async {
  await tester.tap(libraryPodcast(title));
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.ensureVisible(find.byKey(ValueKey('tab-$name')));
  await tester.pump();
  await tester.tap(find.byKey(ValueKey('tab-$name')));
  await tester.pumpAndSettle();
}

Future<void> _pickSort(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.byKey(const ValueKey('episode-sort')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('episode-sort')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _toggleArchived(WidgetTester tester) async {
  await tester.tap(find.byTooltip(l10n.podcastFilterMenu));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.podcastShowArchived));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the sort control reads "Sort: X" and has the two orders', (
    tester,
  ) async {
    await _pump(tester, InMemoryScreenPreferences());
    await _openPodcast(tester, 'Alpha');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    expect(_titles(tester), ['a-new', 'a-old']);

    await tester.tap(find.byKey(const ValueKey('episode-sort')));
    await tester.pumpAndSettle();
    final items = tester
        .widgetList<CheckedPopupMenuItem<EpisodeSort>>(
          find.byType(CheckedPopupMenuItem<EpisodeSort>),
        )
        .toList();
    expect(items.map((i) => i.value), EpisodeSort.values);
    expect(items.map((i) => i.value), [
      EpisodeSort.newest,
      EpisodeSort.oldest,
      EpisodeSort.longest,
      EpisodeSort.shortest,
    ]);
    expect(find.text(l10n.smartListSortLongest), findsOneWidget);
    expect(find.text(l10n.smartListSortShortest), findsOneWidget);
    expect(items.map((i) => i.checked), [true, false, false, false]);

    await tester.tap(find.text(l10n.sortOldestFirst));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['a-old', 'a-new']);
  });

  testWidgets('the filter menu holds only Show archived', (tester) async {
    await _pump(tester, InMemoryScreenPreferences());
    await _openPodcast(tester, 'Alpha');
    await tester.tap(find.byTooltip(l10n.podcastFilterMenu));
    await tester.pumpAndSettle();
    expect(find.byType(CheckedPopupMenuItem<bool>), findsOneWidget);
    expect(find.text(l10n.podcastShowArchived), findsOneWidget);
    expect(find.text(l10n.sortNewestFirst), findsNothing);
    expect(find.text(l10n.sortOldestFirst), findsNothing);
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: find.byKey(const ValueKey('episode-filter-menu')),
              matching: find.byType(Icon),
            ),
          )
          .icon,
      Icons.filter_list,
    );
    // Sort uses the sort icon, never the filter icon.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('episode-sort')),
        matching: find.byIcon(Icons.sort),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tab, order and Show archived apply to every podcast', (
    tester,
  ) async {
    await _pump(tester, InMemoryScreenPreferences());
    await _openPodcast(tester, 'Alpha');
    await _tab(tester, 'all');
    await _pickSort(tester, l10n.sortOldestFirst);
    expect(_titles(tester), ['a-old', 'a-done', 'a-new']);
    await _back(tester);

    await _openPodcast(tester, 'Bravo');
    expect(_titles(tester), ['b-old', 'b-done', 'b-new']);
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    await _toggleArchived(tester);
    expect(_titles(tester), ['b-gone']);
    await _back(tester);

    await _openPodcast(tester, 'Alpha');
    expect(_titles(tester), ['a-gone']);
    expect(find.byKey(const ValueKey('archived-heading')), findsOneWidget);
  });

  testWidgets('the choices survive a fresh app on the same store', (
    tester,
  ) async {
    final store = InMemoryScreenPreferences();
    await _pump(tester, store);
    await _openPodcast(tester, 'Alpha');
    await _tab(tester, 'all');
    await _pickSort(tester, l10n.sortOldestFirst);
    await _toggleArchived(tester);

    await _pump(tester, store);
    await _openPodcast(tester, 'Bravo');
    expect(_titles(tester), ['b-gone']);
    await _toggleArchived(tester);
    expect(_titles(tester), ['b-old', 'b-done', 'b-new']);
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
  });

  testWidgets('a serial podcast starts oldest first until an order is picked', (
    tester,
  ) async {
    await _pump(
      tester,
      InMemoryScreenPreferences(),
      podcasts: [_alpha, _serial],
    );
    await _openPodcast(tester, 'Serial');
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['s-1', 's-2']);
    await _back(tester);

    await _openPodcast(tester, 'Alpha');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    await _pickSort(tester, l10n.sortNewestFirst);
    await _back(tester);

    // The picked order now rules every podcast, the serial one too.
    await _openPodcast(tester, 'Serial');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    expect(_titles(tester), ['s-2', 's-1']);
  });

  test('sort and filter labels are translated (es, ca)', () {
    for (final code in ['es', 'ca']) {
      final loc = lookupAppLocalizations(Locale(code));
      expect(loc.sortNewestFirst, isNot(l10n.sortNewestFirst), reason: code);
      expect(loc.sortOldestFirst, isNot(l10n.sortOldestFirst), reason: code);
      expect(loc.sortButton('X'), isNot(l10n.sortButton('X')), reason: code);
      expect(loc.sortButton('X'), contains('X'));
      expect(loc.historyFilter, isNot(l10n.historyFilter), reason: code);
      expect(loc.smartListSortShortest, isNot(l10n.smartListSortShortest));
    }
  });
}
