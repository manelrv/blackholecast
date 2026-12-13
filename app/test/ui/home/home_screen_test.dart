import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/podcast.dart';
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
  });

  group('new episodes', () {
    final alpha = _show('Alpha', {
      'Fresh': _today,
      'Yesterdays': _yesterday,
      'Midweek': _earlier,
      'Ancient': _tooOld,
    });

    testWidgets('are grouped Today, Yesterday, Earlier, newest first', (
      tester,
    ) async {
      await _pump(tester, [alpha]);
      expect(find.byKey(const ValueKey('home-new-episodes')), findsOneWidget);
      expect(find.text(l10n.homeNewEpisodes), findsOneWidget);
      expect(find.text(l10n.homeNewEpisodesWindow), findsOneWidget);
      expect(_rows, findsNWidgets(3));
      final order = [
        find.text(l10n.historyToday),
        _row(alpha, 'Fresh'),
        find.text(l10n.historyYesterday),
        _row(alpha, 'Yesterdays'),
        find.text(l10n.homeEarlier),
        _row(alpha, 'Midweek'),
      ];
      for (final f in order) {
        expect(f, findsOneWidget);
      }
      final ys = [for (final f in order) _y(tester, f)];
      expect(ys, [...ys]..sort());
      // The meta line names the podcast.
      expect(
        find.descendant(of: _row(alpha, 'Fresh'), matching: find.text('Alpha')),
        findsOneWidget,
      );
      // Older than 7 days: not new.
      expect(_row(alpha, 'Ancient'), findsNothing);
      // Three rows: no "See all".
      expect(find.byKey(const ValueKey('home-new-episodes-all')), findsNothing);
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

    group('more than five', () {
      final busy = _show('Busy', {
        for (var i = 0; i < 7; i++)
          'Ep$i': _today.subtract(Duration(minutes: i)),
      });

      testWidgets('show five and a See all button with the count', (
        tester,
      ) async {
        await _pump(tester, [busy]);
        expect(_rows, findsNWidgets(5));
        expect(_row(busy, 'Ep4'), findsOneWidget);
        expect(_row(busy, 'Ep5'), findsNothing);
        final all = find.byKey(const ValueKey('home-new-episodes-all'));
        await _reveal(tester, all);
        expect(
          find.descendant(of: all, matching: find.text(l10n.homeSeeAll(7))),
          findsOneWidget,
        );
        expect(l10n.homeSeeAll(7), 'See all 7');
      });

      testWidgets('See all opens the full list, back returns to Home', (
        tester,
      ) async {
        await _pump(tester, [busy]);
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
        expect(_rows, findsNWidgets(7));
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
        expect(_rows, findsNWidgets(5));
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
      await _pump(tester, [
        _show('Alpha', {'Fresh': _today}),
      ], locale: locale);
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
