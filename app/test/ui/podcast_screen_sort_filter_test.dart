import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/ui/podcast/episode_filter_bar.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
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
  FakePlaybackSettingsRepository? settings,
  FakePodcastPlaybackSettingsRepository? podcastSettings,
}) => pumpApp(
  tester,
  FakePodcastRepository(podcasts ?? [_alpha, _bravo]),
  episodeStates: _states(),
  settings: settings,
  podcastPlayback: podcastSettings,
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
  testWidgets('the sort control reads "Sort: X" and offers "Default (X)" and '
      'the four orders', (tester) async {
    await _pump(tester, InMemoryScreenPreferences());
    await _openPodcast(tester, 'Alpha');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    expect(_titles(tester), ['a-new', 'a-old']);

    await tester.tap(find.byKey(const ValueKey('episode-sort')));
    await tester.pumpAndSettle();
    final items = tester
        .widgetList<CheckedPopupMenuItem<EpisodeSortChoice>>(
          find.byType(CheckedPopupMenuItem<EpisodeSortChoice>),
        )
        .toList();
    expect(items.map((i) => i.value), EpisodeSortChoice.values);
    expect(items.map((i) => i.value), [
      EpisodeSortChoice.byDefault,
      EpisodeSortChoice.newest,
      EpisodeSortChoice.oldest,
      EpisodeSortChoice.longest,
      EpisodeSortChoice.shortest,
    ]);
    expect(
      find.text(l10n.sortDefaultOption(l10n.sortNewestFirst)),
      findsOneWidget,
    );
    expect(find.text(l10n.smartListSortLongest), findsOneWidget);
    expect(find.text(l10n.smartListSortShortest), findsOneWidget);
    expect(items.map((i) => i.checked), [true, false, false, false, false]);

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

  testWidgets('tab and Show archived apply to every podcast; the order only to '
      'the podcast it was picked on (S4, S5)', (tester) async {
    await _pump(tester, InMemoryScreenPreferences());
    await _openPodcast(tester, 'Alpha');
    await _tab(tester, 'all');
    await _pickSort(tester, l10n.sortOldestFirst);
    expect(_titles(tester), ['a-old', 'a-done', 'a-new']);
    await _back(tester);

    await _openPodcast(tester, 'Bravo');
    // Same tab, but the order is Bravo's own: still the default.
    expect(_titles(tester), ['b-new', 'b-done', 'b-old']);
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    await _toggleArchived(tester);
    expect(_titles(tester), ['b-gone']);
    await _back(tester);

    await _openPodcast(tester, 'Alpha');
    expect(_titles(tester), ['a-gone']);
    expect(find.byKey(const ValueKey('archived-heading')), findsOneWidget);
  });

  testWidgets('a podcast keeps its order across a fresh app (S1)', (
    tester,
  ) async {
    final store = InMemoryScreenPreferences();
    final podcastSettings = FakePodcastPlaybackSettingsRepository();
    await _pump(tester, store, podcastSettings: podcastSettings);
    await _openPodcast(tester, 'Alpha');
    await _tab(tester, 'all');
    await _pickSort(tester, l10n.sortOldestFirst);
    expect(podcastSettings.episodeSortCalls, [
      (_alpha.feedUrl, EpisodeSort.oldest),
    ]);

    await _pump(tester, store, podcastSettings: podcastSettings);
    await _openPodcast(tester, 'Alpha');
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['a-old', 'a-done', 'a-new']);
    await _back(tester);
    await _openPodcast(tester, 'Bravo');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
  });

  testWidgets('an episodic podcast follows the global default; changing the '
      'default leaves a podcast with its own order alone (S2)', (tester) async {
    final settings = FakePlaybackSettingsRepository(
      const PlaybackSettings(defaultEpisodeSort: EpisodeSort.oldest),
    );
    final podcastSettings = FakePodcastPlaybackSettingsRepository()
      ..seed(
        _bravo.feedUrl,
        const PodcastPlaybackSettings(episodeSort: EpisodeSort.newest),
      );
    await _pump(
      tester,
      InMemoryScreenPreferences(),
      settings: settings,
      podcastSettings: podcastSettings,
    );
    await _openPodcast(tester, 'Alpha');
    await _tab(tester, 'all');
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['a-old', 'a-done', 'a-new']);
    await _back(tester);
    await _openPodcast(tester, 'Bravo');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    expect(_titles(tester), ['b-new', 'b-done', 'b-old']);
    await _back(tester);

    await settings.setDefaultEpisodeSort(EpisodeSort.longest);
    await tester.pumpAndSettle();
    await _openPodcast(tester, 'Bravo');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    expect(_titles(tester), ['b-new', 'b-done', 'b-old']);
    expect(podcastSettings.episodeSortCalls, isEmpty);
  });

  testWidgets('"Default (X)" clears the podcast\'s own order and follows the '
      'global again (S5)', (tester) async {
    final settings = FakePlaybackSettingsRepository(
      const PlaybackSettings(defaultEpisodeSort: EpisodeSort.oldest),
    );
    final podcastSettings = FakePodcastPlaybackSettingsRepository()
      ..seed(
        _alpha.feedUrl,
        const PodcastPlaybackSettings(episodeSort: EpisodeSort.newest),
      );
    await _pump(
      tester,
      InMemoryScreenPreferences(),
      settings: settings,
      podcastSettings: podcastSettings,
    );
    await _openPodcast(tester, 'Alpha');
    expect(find.text(l10n.sortButton(l10n.sortNewestFirst)), findsOneWidget);
    await _pickSort(tester, l10n.sortDefaultOption(l10n.sortOldestFirst));
    expect(podcastSettings.episodeSortCalls, [(_alpha.feedUrl, null)]);
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['a-old', 'a-new']);
    expect(podcastSettings.of(_alpha.feedUrl).episodeSort, isNull);
  });

  testWidgets('a serial podcast starts oldest first whatever the global '
      'default, until its own order is picked (S3)', (tester) async {
    final settings = FakePlaybackSettingsRepository(
      const PlaybackSettings(defaultEpisodeSort: EpisodeSort.longest),
    );
    final podcastSettings = FakePodcastPlaybackSettingsRepository();
    await _pump(
      tester,
      InMemoryScreenPreferences(),
      podcasts: [_alpha, _serial],
      settings: settings,
      podcastSettings: podcastSettings,
    );
    await _openPodcast(tester, 'Serial');
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['s-1', 's-2']);
    await tester.tap(find.byKey(const ValueKey('episode-sort')));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.sortDefaultOption(l10n.sortOldestFirst)),
      findsOneWidget,
    );
    await tester.tap(find.text(l10n.sortDefaultOption(l10n.sortOldestFirst)));
    await tester.pumpAndSettle();
    await _back(tester);

    // Picking an order on an episodic podcast does not reach the serial one.
    await _openPodcast(tester, 'Alpha');
    expect(
      find.text(l10n.sortButton(l10n.smartListSortLongest)),
      findsOneWidget,
    );
    await _pickSort(tester, l10n.sortOldestFirst);
    await _back(tester);
    await _openPodcast(tester, 'Serial');
    expect(find.text(l10n.sortButton(l10n.sortOldestFirst)), findsOneWidget);
    expect(_titles(tester), ['s-1', 's-2']);

    // Its own order does apply to it.
    await _pickSort(tester, l10n.sortNewestFirst);
    expect(_titles(tester), ['s-2', 's-1']);
    expect(podcastSettings.of(_serial.feedUrl).episodeSort, EpisodeSort.newest);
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
      expect(
        loc.sortDefaultOption('X'),
        isNot(l10n.sortDefaultOption('X')),
        reason: code,
      );
      expect(loc.sortDefaultOption('X'), contains('X'));
    }
  });
}
