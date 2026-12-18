import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/bookmarks/bookmarks_screen.dart';
import 'package:blackholecast/ui/downloads/downloads_screen.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:blackholecast/ui/home/new_episodes.dart';
import 'package:blackholecast/ui/stats/stats_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_bookmark_repository.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_history_repository.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// Local noon of Sunday 2026-05-10: "now" of every test.
final now = DateTime(2026, 5, 10, 12);

final _today = DateTime(2026, 5, 10, 9);
final _yesterday = DateTime(2026, 5, 9, 18);
final _earlier = DateTime(2026, 5, 5, 8);
final _tooOld = DateTime(2026, 4, 20, 8);

Future<void> _pump(
  WidgetTester tester,
  List<Podcast> podcasts, {
  String locale = 'en',
  FakeEpisodeStateRepository? states,
  FakeQueueRepository? queue,
  FakeDownloadManager? downloads,
  FakeEpisodePlayer? player,
  FakeBookmarkRepository? bookmarks,
  FakeHistoryRepository? history,
  FakeListeningStatsRepository? stats,
  FakePlaybackSettingsRepository? settings,
  FakePodcastPlaybackSettingsRepository? podcastPlayback,
}) => pumpApp(
  tester,
  FakePodcastRepository(podcasts),
  locale: locale,
  tab: ShellTab.home,
  episodeStates: states,
  queue: queue,
  downloads: downloads,
  player: player,
  bookmarks: bookmarks,
  history: history,
  stats: stats,
  settings: settings,
  podcastPlayback: podcastPlayback,
  overrides: [homeClockProvider.overrideWithValue(() => now)],
);

Podcast _show(String title, Map<String, DateTime> episodes) => podcastOf(
  title,
  episodes: [
    for (final e in episodes.entries) episodeOf(e.key, publishedAt: e.value),
  ],
);

Finder get _homeScrollable => find
    .ancestor(
      of: find.byKey(const ValueKey('home-title')),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 100, scrollable: _homeScrollable);
  await tester.pump();
}

Finder _row(Podcast podcast, String guid) =>
    find.byKey(ValueKey('${podcast.feedUrl}\n$guid'));

Finder get _rows => find.byType(NewEpisodeRow);

/// The header button of [podcast]'s block.
Finder _header(Podcast podcast) =>
    find.byKey(ValueKey('new-block-${podcast.feedUrl}'));

Future<void> _toggle(WidgetTester tester, Podcast podcast) async {
  await tester.tap(_header(podcast));
  await tester.pumpAndSettle();
}

/// [n] podcasts with [each] new episodes each, newest first across them.
List<Podcast> _shows(int n, int each) => [
  for (var i = 0; i < n; i++)
    _show('S$i', {
      for (var j = 0; j < each; j++)
        'S$i-$j': _today.subtract(Duration(minutes: i * 10 + j)),
    }),
];

double _y(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

HistoryEntry _entry(String guid, DateTime at) => HistoryEntry(
  feedUrl: Uri.parse('https://h.example.com/feed'),
  guid: guid,
  listenedAt: at.toUtc(),
  episodeTitle: 'Heard $guid',
  podcastTitle: 'H',
  enclosureUrl: Uri.parse('https://h.example.com/$guid.mp3'),
);

Bookmark _bookmark(int n) => Bookmark(
  id: '3f2504e0-4f89-41d3-9a0c-${n.toString().padLeft(12, '0')}',
  feedUrl: Uri.parse('https://example.com/a.xml'),
  guid: 'g$n',
  position: Duration(seconds: n),
  note: 'note $n',
  createdAt: DateTime.utc(2026, 5, 1, 12, n),
);

Finder _tile(String id) => find.byKey(ValueKey('home-activity-$id'));

Finder _inTile(String id, String text) =>
    find.descendant(of: _tile(id), matching: find.text(text));

void main() {
  group('start', () {
    testWidgets('the app opens on Home', (tester) async {
      await pumpApp(tester, FakePodcastRepository(), tab: ShellTab.home);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-title'))).data,
        l10n.navHome,
      );
      expect(find.byKey(const ValueKey('library-title')), findsNothing);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        ShellTab.home.index,
      );
    });

    testWidgets('the date line follows the clock', (tester) async {
      await _pump(tester, const []);
      expect(find.text('SUN, MAY 10'), findsOneWidget);
    });

    testWidgets('the date line moves to the next day at midnight', (
      tester,
    ) async {
      var clock = DateTime(2026, 11, 24, 23, 59);
      await pumpApp(
        tester,
        FakePodcastRepository(const []),
        tab: ShellTab.home,
        overrides: [homeClockProvider.overrideWithValue(() => clock)],
      );
      expect(find.text('TUE, NOV 24'), findsOneWidget);

      clock = clock.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 1));

      expect(find.text('WED, NOV 25'), findsOneWidget);
    });
  });

  group('new episodes', () {
    testWidgets('See all updates its relative labels at midnight', (
      tester,
    ) async {
      final daily = _show('Daily', {
        'D1': DateTime(2026, 11, 24, 12),
        'D2': DateTime(2026, 11, 24, 11),
      });
      var clock = DateTime(2026, 11, 24, 23, 59);
      await pumpApp(
        tester,
        FakePodcastRepository([daily]),
        tab: ShellTab.home,
        overrides: [homeClockProvider.overrideWithValue(() => clock)],
      );
      final all = find.byKey(const ValueKey('home-new-episodes-all'));
      await _reveal(tester, all);
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.historyToday), findsWidgets);
      expect(find.textContaining(l10n.historyYesterday), findsNothing);

      clock = DateTime(2026, 11, 25, 0, 1);
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();

      expect(find.textContaining(l10n.historyYesterday), findsWidgets);
      expect(find.textContaining(l10n.historyToday), findsNothing);
    });

    final alpha = _show('Alpha', {
      'Fresh': _today,
      'Yesterdays': _yesterday,
      'Midweek': _earlier,
      'Ancient': _tooOld,
    });

    testWidgets('a podcast with several new is one block, newest row first', (
      tester,
    ) async {
      await _pump(tester, [alpha]);
      expect(find.byKey(const ValueKey('home-new-episodes')), findsOneWidget);
      expect(find.text(l10n.homeNewEpisodes), findsOneWidget);
      expect(find.text(l10n.homeNewEpisodesWindow), findsOneWidget);
      // Header: count and the time of the newest, no day labels any more.
      expect(
        find.descendant(
          of: _header(alpha),
          matching: find.textContaining(l10n.homeNewCount(3)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _header(alpha),
          matching: find.textContaining('${l10n.historyToday} 9:00'),
        ),
        findsOneWidget,
      );
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Earlier'), findsNothing);
      // Collapsed: only the newest row, under its header.
      expect(_rows, findsOneWidget);
      expect(_row(alpha, 'Fresh'), findsOneWidget);
      expect(_y(tester, _header(alpha)), lessThan(_y(tester, _rows)));
      // Older than 7 days: not new.
      expect(find.byKey(ValueKey('${alpha.feedUrl}\nAncient')), findsNothing);
      // The block hides two episodes: "See all 3" stays.
      final all = find.byKey(const ValueKey('home-new-episodes-all'));
      await _reveal(tester, all);
      expect(find.text(l10n.homeSeeAll(3)), findsOneWidget);
    });

    testWidgets('a podcast with one new episode is a plain row, no header', (
      tester,
    ) async {
      final solo = _show('Solo', {'One': _yesterday});
      await _pump(tester, [solo]);
      expect(_rows, findsOneWidget);
      expect(_header(solo), findsNothing);
      expect(find.text(l10n.homeNewCount(1)), findsNothing);
      // The row names the podcast and, now that the day labels are gone, when.
      expect(
        find.descendant(of: _row(solo, 'One'), matching: find.text('Solo')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _row(solo, 'One'),
          matching: find.textContaining('${l10n.historyYesterday} 6:00'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('blocks and rows follow the newest episode of each podcast', (
      tester,
    ) async {
      final a = _show('A', {'a1': _earlier, 'a2': _earlier});
      final b = _show('B', {'b1': _yesterday});
      final c = _show('C', {'c1': _today, 'c2': _earlier});
      await _pump(tester, [a, b, c]);
      final order = [_header(c), _row(c, 'c1'), _row(b, 'b1'), _header(a)];
      final ys = [for (final f in order) _y(tester, f)];
      expect(ys, [...ys]..sort());
      expect(_header(b), findsNothing);
      expect(_rows, findsNWidgets(3));
    });

    testWidgets('tapping the header opens the block in place and closes it', (
      tester,
    ) async {
      final other = _show('Other', {'o1': _earlier});
      final handle = tester.ensureSemantics();
      await _pump(tester, [alpha, other]);
      final otherY = _y(tester, _row(other, 'o1'));
      Finder header() => _header(alpha);
      bool expanded() =>
          tester.getSemantics(header()).flagsCollection.isExpanded.index == 1;
      expect(
        tester.getSemantics(header()).label,
        contains('Alpha, ${l10n.homeNewCount(3)}'),
      );
      expect(expanded(), isFalse);
      await _toggle(tester, alpha);
      expect(expanded(), isTrue);
      // All its new episodes, newest first, before the next podcast.
      expect(_rows, findsNWidgets(4));
      final order = [
        _row(alpha, 'Fresh'),
        _row(alpha, 'Yesterdays'),
        _row(alpha, 'Midweek'),
        _row(other, 'o1'),
      ];
      final ys = [for (final f in order) _y(tester, f)];
      expect(ys, [...ys]..sort());
      expect(_y(tester, _row(other, 'o1')), greaterThan(otherY));
      await _toggle(tester, alpha);
      expect(expanded(), isFalse);
      expect(_rows, findsNWidgets(2));
      expect(_row(alpha, 'Yesterdays'), findsNothing);
      expect(_y(tester, _row(other, 'o1')), otherY);
      handle.dispose();
    });

    testWidgets('with reduced motion the block opens at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _pump(tester, [alpha]);
      await tester.tap(_header(alpha));
      await tester.pump();
      expect(_rows, findsNWidgets(3));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('the open state is kept coming back from an episode, and '
        'reset on a new visit', (tester) async {
      await _pump(tester, [alpha]);
      await _toggle(tester, alpha);
      await tester.tap(_row(alpha, 'Yesterdays'));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_rows, findsNWidgets(3));
      // A fresh Home (new visit): collapsed again.
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, [alpha]);
      expect(_rows, findsOneWidget);
    });

    for (final played in ['p3', 'p0']) {
      testWidgets('playing $played keeps the open block open with the rest', (
        tester,
      ) async {
        final partidazo = _show('El Partidazo', {
          for (var i = 0; i < 5; i++)
            'p$i': _today.subtract(Duration(minutes: i)),
        });
        final player = FakeEpisodePlayer();
        final states = FakeEpisodeStateRepository();
        tester.view.physicalSize =
            const Size(390, 844) * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        await _pump(
          tester,
          [
            for (var i = 0; i < 3; i++)
              _show('Other $i', {'o$i': _today.add(Duration(minutes: 5 + i))}),
            partidazo,
          ],
          player: player,
          states: states,
        );
        await _toggle(tester, partidazo);
        await _reveal(tester, _row(partidazo, played));
        expect(_rows, findsNWidgets(8));
        await tester.tap(
          find.descendant(
            of: _row(partidazo, played),
            matching: find.byKey(ValueKey('play-$played')),
          ),
        );
        await tester.pump();
        // What playing does: the player has it, and it is started.
        player.emit(
          PlaybackState(
            podcast: partidazo,
            episode: partidazo.episodes.firstWhere((e) => e.guid == played),
            playing: true,
          ),
        );
        await states.savePosition(
          partidazo.feedUrl,
          played,
          const Duration(seconds: 5),
        );
        await tester.pumpAndSettle();
        expect(_rows, findsNWidgets(7));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('home-new-episodes')),
            matching: _row(partidazo, played),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: _header(partidazo),
            matching: find.textContaining(l10n.homeNewCount(4)),
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('playing the newest episode of a block keeps its place on '
        'Home among six podcasts', (tester) async {
      final cope = _show('COPE', {
        'c0': _today,
        'c1': _today.subtract(const Duration(hours: 20)),
        'c2': _today.subtract(const Duration(hours: 21)),
      });
      final others = [
        for (var i = 0; i < 5; i++)
          _show('Other $i', {'o$i': _today.subtract(Duration(hours: 2 + i))}),
      ];
      final states = FakeEpisodeStateRepository();
      await _pump(tester, [...others, cope], states: states);
      expect(_header(cope), findsOneWidget);
      await states.savePosition(cope.feedUrl, 'c0', const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(_header(cope), findsOneWidget);
      expect(
        find.descendant(
          of: _header(cope),
          matching: find.textContaining(l10n.homeNewCount(2)),
        ),
        findsOneWidget,
      );
      expect(_row(cope, 'c1'), findsOneWidget);
    });

    testWidgets('the count follows played, and a block that empties goes', (
      tester,
    ) async {
      final states = FakeEpisodeStateRepository();
      await _pump(tester, [alpha], states: states);
      Finder count(int n) => find.descendant(
        of: _header(alpha),
        matching: find.textContaining(l10n.homeNewCount(n)),
      );
      expect(count(3), findsOneWidget);
      await states.markPlayed(alpha.feedUrl, 'Fresh');
      await tester.pumpAndSettle();
      expect(count(2), findsOneWidget);
      // The newest row is now the next one.
      expect(_row(alpha, 'Yesterdays'), findsOneWidget);
      // One left: a plain row, the header is gone.
      await states.archive(alpha.feedUrl, 'Yesterdays');
      await tester.pumpAndSettle();
      expect(_header(alpha), findsNothing);
      expect(_row(alpha, 'Midweek'), findsOneWidget);
      await states.savePosition(
        alpha.feedUrl,
        'Midweek',
        const Duration(minutes: 1),
      );
      await tester.pumpAndSettle();
      expect(_rows, findsNothing);
      expect(find.byKey(const ValueKey('home-new-episodes')), findsNothing);
    });

    testWidgets('leave out played, started and archived episodes', (
      tester,
    ) async {
      final show = _show('Beta', {
        'Played': _today,
        'Started': _today.subtract(const Duration(minutes: 1)),
        'Archived': _today.subtract(const Duration(minutes: 2)),
        'Untouched': _today.subtract(const Duration(minutes: 3)),
      });
      final states = FakeEpisodeStateRepository()
        ..seed(show.feedUrl, 'Played', const EpisodeState(played: true))
        ..seed(
          show.feedUrl,
          'Started',
          const EpisodeState(position: Duration(minutes: 1)),
        )
        ..seed(show.feedUrl, 'Archived', const EpisodeState(archived: true));
      await _pump(tester, [show], states: states);
      expect(_rows, findsOneWidget);
      expect(_row(show, 'Untouched'), findsOneWidget);
    });

    testWidgets('the block is hidden when there are none', (tester) async {
      final stale = _show('Old', {'One': _tooOld});
      await _pump(tester, [stale]);
      expect(find.byKey(const ValueKey('home-new-episodes')), findsNothing);
      expect(find.text(l10n.homeNewEpisodes), findsNothing);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
    });

    group('more than five podcasts', () {
      // 7 podcasts, 2 new episodes each: 14 episodes.
      final many = _shows(7, 2);

      testWidgets('show five and a See all button with the episode count', (
        tester,
      ) async {
        await _pump(tester, many);
        for (var i = 0; i < 5; i++) {
          expect(_header(many[i]), findsOneWidget);
        }
        expect(_header(many[5]), findsNothing);
        expect(_rows, findsNWidgets(5));
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        expect(
          find.descendant(of: all, matching: find.text(l10n.homeSeeAll(14))),
          findsOneWidget,
        );
        expect(l10n.homeSeeAll(14), 'See all 14');
      });

      testWidgets('single rows count as podcasts too', (tester) async {
        final six = _shows(6, 1);
        await _pump(tester, six);
        expect(_rows, findsNWidgets(5));
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        expect(find.text(l10n.homeSeeAll(6)), findsOneWidget);
      });

      testWidgets('exactly five single rows: every episode shows, no See all', (
        tester,
      ) async {
        await _pump(tester, _shows(5, 1));
        expect(_rows, findsNWidgets(5));
        expect(
          find.byKey(const ValueKey('home-new-episodes-all')),
          findsNothing,
        );
      });

      testWidgets('a collapsed block keeps See all with the episode total, '
          'and opening it does not move the button away', (tester) async {
        final big = _show('Big', {
          for (var i = 0; i < 5; i++)
            'b$i': _today.subtract(Duration(minutes: i)),
        });
        final others = [
          for (var i = 0; i < 3; i++)
            _show('O$i', {'o$i': _yesterday.subtract(Duration(minutes: i))}),
        ];
        await _pump(tester, [big, ...others]);
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        expect(find.text(l10n.homeSeeAll(8)), findsOneWidget);
        await _toggle(tester, big);
        await _reveal(tester, all);
        expect(find.text(l10n.homeSeeAll(8)), findsOneWidget);
      });

      testWidgets('three single rows: no See all', (tester) async {
        await _pump(tester, _shows(3, 1));
        expect(_rows, findsNWidgets(3));
        expect(
          find.byKey(const ValueKey('home-new-episodes-all')),
          findsNothing,
        );
      });

      testWidgets('See all opens the full list, back returns to Home', (
        tester,
      ) async {
        await _pump(tester, many);
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(find.byType(NewEpisodesScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(NewEpisodesScreen),
            matching: find.text(l10n.homeNewEpisodes),
          ),
          findsOneWidget,
        );
        // The full screen has the same collapsible blocks, collapsed: the
        // newest row of each of the 3 podcasts that have several, and every
        // podcast (no limit of 5).
        expect(_header(many[0]), findsOneWidget);
        expect(_rows, findsNWidgets(many.length));
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
        expect(_rows, findsNWidgets(5));
      });
    });

    group('the order inside a block (D45)', () {
      // Three new episodes a0 (newest), a1, a2 (oldest) with these lengths.
      Podcast show(
        String title, {
        PodcastType type = PodcastType.episodic,
        bool lengths = false,
      }) => podcastOf(
        title,
        type: type,
        episodes: [
          for (var i = 0; i < 3; i++)
            episodeOf(
              '${title[0]}$i',
              publishedAt: _today.subtract(Duration(hours: i)),
              season: type == PodcastType.serial ? 1 : null,
              number: type == PodcastType.serial ? (3 - i).toDouble() : null,
              duration: lengths
                  ? Duration(minutes: 10 + (i == 1 ? 50 : i))
                  : null,
            ),
        ],
      );
      // A second podcast so "See all" always exists and COPE-like blocks sit
      // beside another.
      final other = _show('Zeta', {
        'z0': _today.subtract(const Duration(days: 3)),
        'z1': _today.subtract(const Duration(days: 3, hours: 1)),
      });

      for (final full in [false, true]) {
        final where = full ? 'the full list' : 'Home';

        Future<void> open(
          WidgetTester tester,
          Podcast podcast, {
          FakePlaybackSettingsRepository? settings,
          FakePodcastPlaybackSettingsRepository? own,
        }) async {
          await _pump(
            tester,
            [podcast, other],
            settings: settings,
            podcastPlayback: own,
          );
          if (full) {
            final all = find.byKey(const ValueKey('home-new-episodes-all'));
            await _reveal(tester, all);
            await tester.tap(all);
            await tester.pumpAndSettle();
            expect(find.byType(NewEpisodesScreen), findsOneWidget);
          }
        }

        /// The guids of [podcast]'s rows, top to bottom, header closed then
        /// open.
        Future<List<List<String>>> shown(
          WidgetTester tester,
          Podcast podcast,
        ) async {
          List<String> rows() {
            final found =
                [
                  for (final e in podcast.episodes)
                    if (_row(podcast, e.guid).evaluate().isNotEmpty) e.guid,
                ]..sort(
                  (a, b) => _y(
                    tester,
                    _row(podcast, a),
                  ).compareTo(_y(tester, _row(podcast, b))),
                );
            return found;
          }

          final closed = rows();
          await _toggle(tester, podcast);
          return [closed, rows()];
        }

        testWidgets('$where: a serial podcast shows the oldest first', (
          tester,
        ) async {
          final serial = show('Serial', type: PodcastType.serial);
          await open(tester, serial);
          // number 1 is S2, the oldest.
          expect(await shown(tester, serial), [
            ['S2'],
            ['S2', 'S1', 'S0'],
          ]);
        });

        testWidgets('$where: its own "oldest" order applies', (tester) async {
          final p = show('Alpha');
          final own = FakePodcastPlaybackSettingsRepository()
            ..seed(
              p.feedUrl,
              const PodcastPlaybackSettings(episodeSort: EpisodeSort.oldest),
            );
          await open(tester, p, own: own);
          expect(await shown(tester, p), [
            ['A2'],
            ['A2', 'A1', 'A0'],
          ]);
        });

        testWidgets('$where: with no order of its own it follows the global '
            'default', (tester) async {
          final p = show('Alpha');
          await open(tester, p);
          expect(await shown(tester, p), [
            ['A0'],
            ['A0', 'A1', 'A2'],
          ]);
        });

        testWidgets('$where: the global default "oldest" applies', (
          tester,
        ) async {
          final p = show('Alpha');
          await open(
            tester,
            p,
            settings: FakePlaybackSettingsRepository(
              const PlaybackSettings(defaultEpisodeSort: EpisodeSort.oldest),
            ),
          );
          expect(await shown(tester, p), [
            ['A2'],
            ['A2', 'A1', 'A0'],
          ]);
        });

        testWidgets('$where: a podcast set to longest falls back to newest', (
          tester,
        ) async {
          final p = show('Alpha', lengths: true);
          final own = FakePodcastPlaybackSettingsRepository()
            ..seed(
              p.feedUrl,
              const PodcastPlaybackSettings(episodeSort: EpisodeSort.longest),
            );
          await open(tester, p, own: own);
          expect(await shown(tester, p), [
            ['A0'],
            ['A0', 'A1', 'A2'],
          ]);
        });

        testWidgets('$where: changing the order updates the block', (
          tester,
        ) async {
          final p = show('Alpha');
          final own = FakePodcastPlaybackSettingsRepository();
          final settings = FakePlaybackSettingsRepository();
          await open(tester, p, own: own, settings: settings);
          expect(await shown(tester, p), [
            ['A0'],
            ['A0', 'A1', 'A2'],
          ]);
          own.seed(
            p.feedUrl,
            const PodcastPlaybackSettings(episodeSort: EpisodeSort.oldest),
          );
          await tester.pumpAndSettle();
          expect(_row(p, 'A2'), findsOneWidget);
          expect(_row(p, 'A0'), findsOneWidget);
          expect(
            _y(tester, _row(p, 'A2')),
            lessThan(_y(tester, _row(p, 'A0'))),
          );
          // Back to the default, and the default changes.
          own.seed(p.feedUrl, const PodcastPlaybackSettings());
          await tester.pumpAndSettle();
          expect(
            _y(tester, _row(p, 'A0')),
            lessThan(_y(tester, _row(p, 'A2'))),
          );
          await settings.setDefaultEpisodeSort(EpisodeSort.oldest);
          await tester.pumpAndSettle();
          expect(
            _y(tester, _row(p, 'A2')),
            lessThan(_y(tester, _row(p, 'A0'))),
          );
        });
      }
    });

    group('the full list (See all)', () {
      final cope = _show('COPE', {
        for (var i = 0; i < 4; i++)
          'c$i': _today.subtract(Duration(minutes: i)),
      });
      final singles = [
        for (var i = 0; i < 6; i++)
          _show('Single $i', {'s$i': _today.subtract(Duration(hours: 2 + i))}),
      ];

      Future<void> openAll(
        WidgetTester tester, {
        FakeEpisodeStateRepository? states,
        FakeEpisodePlayer? player,
      }) async {
        await _pump(tester, [cope, ...singles], states: states, player: player);
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(find.byType(NewEpisodesScreen), findsOneWidget);
      }

      testWidgets('blocks for several, plain rows for one, every podcast, '
          'collapsed, no day labels', (tester) async {
        await openAll(tester);
        expect(_header(cope), findsOneWidget);
        for (final s in singles) {
          expect(_header(s), findsNothing);
        }
        // 1 newest row of COPE + 6 single rows: all 7 podcasts, not 5.
        expect(_rows, findsNWidgets(7));
        expect(_row(cope, 'c0'), findsOneWidget);
        expect(_row(cope, 'c1'), findsNothing);
        expect(find.text('Earlier'), findsNothing);
        expect(find.text(l10n.historyYesterday), findsNothing);
        expect(
          find.descendant(
            of: find.byType(NewEpisodesScreen),
            matching: find.text(l10n.historyToday),
          ),
          findsNothing,
        );
      });

      testWidgets('the header opens and closes the block, with semantics', (
        tester,
      ) async {
        await openAll(tester);
        final semantics = tester.ensureSemantics();
        bool expanded() =>
            tester
                .getSemantics(_header(cope))
                .flagsCollection
                .isExpanded
                .index ==
            1;
        expect(expanded(), isFalse);
        await _toggle(tester, cope);
        expect(_rows, findsNWidgets(10));
        expect(expanded(), isTrue);
        await _toggle(tester, cope);
        expect(_rows, findsNWidgets(7));
        expect(expanded(), isFalse);
        semantics.dispose();
      });

      testWidgets('the open state is kept while the screen lives and reset '
          'when it is opened again', (tester) async {
        await openAll(tester);
        await _toggle(tester, cope);
        await tester.tap(_row(cope, 'c1'));
        await tester.pumpAndSettle();
        expect(find.byType(EpisodeDetailScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(_rows, findsNWidgets(10));
        await tester.pageBack();
        await tester.pumpAndSettle();
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        await tester.tap(all);
        await tester.pumpAndSettle();
        expect(_rows, findsNWidgets(7));
      });

      testWidgets('Play on a row starts it', (tester) async {
        final player = FakeEpisodePlayer();
        await openAll(tester, player: player);
        await _toggle(tester, cope);
        await tester.tap(find.byKey(const ValueKey('play-c2')));
        await tester.pump();
        expect(player.playCalls.map((c) => c.$2.guid), ['c2']);
      });

      testWidgets('playing the newest of a block keeps the block in place '
          'and the counter follows', (tester) async {
        final states = FakeEpisodeStateRepository();
        await openAll(tester, states: states);
        await states.savePosition(
          cope.feedUrl,
          'c0',
          const Duration(seconds: 5),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: _header(cope),
            matching: find.textContaining(l10n.homeNewCount(3)),
          ),
          findsOneWidget,
        );
        expect(_row(cope, 'c1'), findsOneWidget);
        // Still the first block, above the single rows.
        expect(
          _y(tester, _header(cope)),
          lessThan(_y(tester, _row(singles[0], 's0'))),
        );
        await states.markPlayed(cope.feedUrl, 'c1');
        await states.markPlayed(cope.feedUrl, 'c2');
        await tester.pumpAndSettle();
        // One left: a plain row.
        expect(_header(cope), findsNothing);
        expect(_row(cope, 'c3'), findsOneWidget);
      });
    });

    testWidgets('tapping a row opens the episode detail', (tester) async {
      await _pump(tester, [alpha]);
      await tester.tap(_row(alpha, 'Fresh'));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(
        tester
            .widget<EpisodeDetailScreen>(find.byType(EpisodeDetailScreen))
            .episode
            .guid,
        'Fresh',
      );
    });

    testWidgets('a long press and a right-click open the episode actions', (
      tester,
    ) async {
      await _pump(tester, [alpha]);
      for (final secondary in [false, true]) {
        if (secondary) {
          await tester.tap(_row(alpha, 'Fresh'), buttons: kSecondaryButton);
        } else {
          await tester.longPress(_row(alpha, 'Fresh'));
        }
        await tester.pumpAndSettle();
        for (final label in [
          l10n.episodeDownload,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuPlayNext,
        ]) {
          expect(find.text(label), findsOneWidget, reason: '$secondary $label');
        }
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
        expect(find.text(l10n.episodeDownload), findsNothing);
      }
      expect(find.byType(EpisodeDetailScreen), findsNothing);
    });

    testWidgets('the row has Play, not an add-to-queue button', (tester) async {
      await _pump(tester, [alpha]);
      final row = _row(alpha, 'Fresh');
      expect(
        find.descendant(
          of: row,
          matching: find.byKey(const ValueKey('play-Fresh')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.byTooltip(l10n.episodeMenuAddLast),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: row, matching: find.byIcon(Icons.playlist_add)),
        findsNothing,
      );
    });

    testWidgets('Play starts the episode like the podcast list', (
      tester,
    ) async {
      final player = FakeEpisodePlayer();
      await _pump(tester, [alpha], player: player);
      await _toggle(tester, alpha);
      await tester.tap(
        find.descendant(
          of: _row(alpha, 'Yesterdays'),
          matching: find.byKey(const ValueKey('play-Yesterdays')),
        ),
      );
      await tester.pump();
      expect(player.playCalls.map((c) => c.$2.guid), ['Yesterdays']);
      // The tap did not open the detail.
      expect(find.byType(EpisodeDetailScreen), findsNothing);
    });

    testWidgets('the playing episode shows Pause; tapping it pauses', (
      tester,
    ) async {
      final player = FakeEpisodePlayer();
      await _pump(tester, [alpha], player: player);
      await _toggle(tester, alpha);
      player.emit(
        PlaybackState(
          podcast: alpha,
          episode: alpha.episodes.firstWhere((e) => e.guid == 'Fresh'),
          playing: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _row(alpha, 'Fresh'),
          matching: find.byIcon(Icons.pause),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _row(alpha, 'Yesterdays'),
          matching: find.byIcon(Icons.pause),
        ),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('play-Fresh')));
      await tester.pump();
      expect(player.pauseCalls, 1);
    });

    testWidgets('the long-press menu still adds the episode at the end', (
      tester,
    ) async {
      final queued = podcastOf('Queued', episodes: [episodeOf('First')]);
      final queue = FakeQueueRepository([(queued, queued.episodes.single)]);
      await _pump(tester, [alpha], queue: queue);
      await _toggle(tester, alpha);
      await tester.longPress(_row(alpha, 'Yesterdays'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeMenuAddLast));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(queue.current.map((e) => e.episode.guid), ['First', 'Yesterdays']);
      expect(queue.writes, ['addLast']);
      expect(find.text(l10n.queueAddedLast), findsOneWidget);
    });
  });

  group('your activity', () {
    testWidgets('says Nothing yet on every tile when it is empty', (
      tester,
    ) async {
      // With no subscription at all Home shows "Start here" instead.
      await _pump(tester, [podcastOf('A')]);
      await _reveal(tester, _tile('stats'));
      expect(find.text(l10n.homeActivity), findsOneWidget);
      for (final (id, title) in [
        ('history', l10n.historyTitle),
        ('downloads', l10n.downloadsTitle),
        ('bookmarks', l10n.bookmarksTitle),
        ('stats', l10n.statsTitle),
      ]) {
        expect(_inTile(id, title), findsOneWidget);
        expect(_inTile(id, l10n.homeNothingYet), findsOneWidget);
      }
    });

    testWidgets('shows a summary of each when there is data', (tester) async {
      final show = podcastOf('A');
      await _pump(
        tester,
        [show],
        history: FakeHistoryRepository([
          _entry('h1', DateTime(2026, 5, 10, 9)),
          _entry('h2', DateTime(2026, 5, 9, 9)),
        ]),
        downloads: FakeDownloadManager([
          EpisodeDownload(
            feedUrl: show.feedUrl,
            guid: 'e1',
            status: DownloadStatus.downloaded,
            bytes: 12500000,
            createdAt: DateTime.utc(2026, 5, 1),
          ),
        ]),
        bookmarks: FakeBookmarkRepository([
          _bookmark(1),
          _bookmark(2),
          _bookmark(3),
        ]),
        stats: FakeListeningStatsRepository()
          ..statsFor = (_, _) => const ListeningStats(
            total: StatsTotals(listened: Duration(hours: 5, minutes: 12)),
          ),
      );
      await _reveal(tester, _tile('stats'));
      expect(_inTile('history', l10n.podcastEpisodeCount(2)), findsOneWidget);
      expect(_inTile('downloads', '12.5 MB'), findsOneWidget);
      expect(_inTile('bookmarks', l10n.homeBookmarkCount(3)), findsOneWidget);
      expect(
        _inTile('stats', l10n.homeStatsWeek('5 h 12 min')),
        findsOneWidget,
      );
      expect(find.text(l10n.homeNothingYet), findsNothing);
    });

    for (final (id, screen) in [
      ('history', HistoryScreen),
      ('downloads', DownloadsScreen),
      ('bookmarks', BookmarksScreen),
      ('stats', StatsScreen),
    ]) {
      testWidgets('the $id tile opens its screen, back returns to Home', (
        tester,
      ) async {
        await _pump(tester, [podcastOf('A')]);
        await openHomeActivity(tester, id);
        expect(find.byType(screen), findsOneWidget);
        await tester.pageBack();
        // Bounded: the downloads screen animates while it is shown.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.byType(screen), findsNothing);
        expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
      });
    }
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale: Home is translated', (tester) async {
      final t = lookupAppLocalizations(Locale(locale));
      final pair = _show('Pair', {'a': _today, 'b': _yesterday});
      await _pump(tester, [
        _show('Alpha', {'Fresh': _today.subtract(const Duration(hours: 1))}),
        pair,
      ], locale: locale);
      // The block header plural: "2 nuevos" / "2 nous", never the English.
      expect(t.homeNewCount(2), isNot(l10n.homeNewCount(2)));
      expect(t.homeNewCount(2), contains('2'));
      expect(
        find.descendant(
          of: _header(pair),
          matching: find.textContaining(t.homeNewCount(2)),
        ),
        findsOneWidget,
      );
      expect(t.navHome, isNot(l10n.navHome));
      expect(t.homeActivity, isNot(l10n.homeActivity));
      expect(t.homeNewEpisodes, isNot(l10n.homeNewEpisodes));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-title'))).data,
        t.navHome,
      );
      expect(find.text(t.homeNewEpisodes), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(t.navHome),
        ),
        findsOneWidget,
      );
      await _reveal(tester, _tile('stats'));
      expect(find.text(t.homeActivity), findsOneWidget);
    });
  }
}
