import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:blackholecast/ui/widgets/empty_state.dart';
import 'package:blackholecast/ui/widgets/filled_search_field.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:blackholecast/ui/widgets/download_control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final _feed = podcastOf('Alpha').feedUrl;

EpisodeDownload _download(
  String guid,
  DownloadStatus status, {
  int bytes = 0,
}) => EpisodeDownload(
  feedUrl: _feed,
  guid: guid,
  status: status,
  bytes: bytes,
  totalBytes: bytes == 0 ? null : bytes,
  createdAt: DateTime.utc(2026, 5, 1),
);

class Opened {
  Opened(this.states, this.downloads, this.queue, this.player);
  final FakeEpisodeStateRepository states;
  final FakeDownloadManager downloads;
  final FakeQueueRepository queue;
  final FakeEpisodePlayer player;
}

Future<Opened> open(
  WidgetTester tester,
  Podcast podcast, {
  Map<String, EpisodeState> states = const {},
  List<EpisodeDownload> downloads = const [],
  void Function(Podcast, Episode)? onTap,
}) async {
  final seeded = FakeEpisodeStateRepository();
  states.forEach((guid, state) => seeded.seed(podcast.feedUrl, guid, state));
  final d = FakeDownloadManager(downloads);
  final q = FakeQueueRepository();
  final p = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    episodeStates: seeded,
    downloads: d,
    queue: q,
    player: p,
    onEpisodeTap: onTap,
  );
  await tester.tap(libraryPodcast(podcast.title));
  await tester.pumpAndSettle();
  return Opened(seeded, d, q, p);
}

Future<void> tab(WidgetTester tester, String name) async {
  await tester.ensureVisible(find.byKey(ValueKey('tab-$name')));
  await tester.pump();
  await tester.tap(find.byKey(ValueKey('tab-$name')));
  await tester.pumpAndSettle();
}

List<String> titles(WidgetTester tester) => tester
    .widgetList<ListTile>(find.byType(ListTile))
    .map((t) => (t.title! as Text).data!)
    .toList();

Finder row(String title) => find.widgetWithText(ListTile, title);

Finder inRow(String title, Finder f) =>
    find.descendant(of: row(title), matching: f);

Future<void> longPress(WidgetTester tester, String title) async {
  await tester.longPress(row(title));
  await tester.pumpAndSettle();
}

BhcColors colorsOf(WidgetTester tester) =>
    BhcColors.of(tester.element(find.byType(Scaffold).last));

/// The decoration of the circle of a row's play control.
BoxDecoration playCircle(WidgetTester tester, String title) => tester
    .widgetList<Container>(
      find.descendant(
        of: find.byKey(ValueKey('play-$title')),
        matching: find.byType(Container),
      ),
    )
    .map((c) => c.decoration)
    .whereType<BoxDecoration>()
    .single;

String metaText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('podcast-meta'))).data!;

final _mixed = podcastOf(
  'Alpha',
  author: 'Al',
  episodes: [
    episodeOf(
      'fresh',
      publishedAt: DateTime.utc(2026, 11, 22),
      duration: const Duration(hours: 1, minutes: 11),
    ),
    episodeOf(
      'half',
      publishedAt: DateTime.utc(2026, 11, 20),
      duration: const Duration(hours: 2),
    ),
    episodeOf('done', publishedAt: DateTime.utc(2026, 11, 18)),
    episodeOf('stored', publishedAt: DateTime.utc(2026, 11, 16)),
    episodeOf('gone', publishedAt: DateTime.utc(2026, 11, 14)),
  ],
);

Map<String, EpisodeState> get _mixedStates => {
  'half': const EpisodeState(position: Duration(minutes: 52)),
  'done': EpisodeState(played: true, playedAt: DateTime.utc(2026, 11, 19)),
  'gone': const EpisodeState(archived: true),
};

List<EpisodeDownload> get _mixedDownloads => [
  _download('stored', DownloadStatus.downloaded, bytes: 188000000),
  _download('done', DownloadStatus.downloaded, bytes: 12000000),
];

void main() {
  group('header', () {
    testWidgets('title, author, meta line with the counts we have', (
      tester,
    ) async {
      await open(tester, _mixed, downloads: _mixedDownloads);
      expect(find.text('Alpha'), findsWidgets);
      expect(find.text('Al'), findsOneWidget);
      expect(metaText(tester), '5 episodes · 2 downloaded · 200.0 MB');
    });

    testWidgets('meta line without downloads is only the episode count', (
      tester,
    ) async {
      await open(tester, _mixed);
      expect(metaText(tester), '5 episodes');
    });

    testWidgets(
      'a single episode is singular; only completed downloads count',
      (tester) async {
        final one = podcastOf('Alpha', episodes: [episodeOf('a')]);
        await open(
          tester,
          one,
          downloads: [_download('a', DownloadStatus.downloading, bytes: 5)],
        );
        expect(metaText(tester), '1 episode');
      },
    );

    testWidgets('the cover sits over the tinted glow', (tester) async {
      await open(tester, _mixed);
      final glow = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('podcast-glow')),
      );
      expect(
        (glow.decoration as BoxDecoration).gradient,
        isA<RadialGradient>(),
      );
      expect(find.byKey(const ValueKey('podcast-cover')), findsOneWidget);
    });

    testWidgets('settings button opens them; no Following button', (
      tester,
    ) async {
      final repo = FakePodcastRepository([_mixed]);
      await pumpApp(tester, repo);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      // Unsubscribing lives only in the menu, behind a confirmation.
      expect(find.byKey(const ValueKey('podcast-following')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('podcast-settings')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.podcastSettingsTitle), findsWidgets);
      expect(repo.unsubscribeCalls, isEmpty);
    });
  });

  group('About', () {
    final long =
        '<p>${List.filled(40, 'Orbiting a black hole.').join(' ')}</p>';

    testWidgets('long text: 3 lines with More; Less collapses; HTML stripped', (
      tester,
    ) async {
      await open(
        tester,
        podcastOf('Alpha', description: long, episodes: [episodeOf('a')]),
      );
      final text = find.byKey(const ValueKey('podcast-about-text'));
      expect(tester.widget<Text>(text).data, isNot(contains('<')));
      expect(tester.widget<Text>(text).maxLines, 3);
      expect(find.text(l10n.podcastAboutMore), findsOneWidget);

      await tester.tap(find.text(l10n.podcastAboutMore));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(text).maxLines, isNull);
      expect(find.text(l10n.podcastAboutLess), findsOneWidget);
      expect(find.text(l10n.podcastAboutMore), findsNothing);

      await tester.tap(find.text(l10n.podcastAboutLess));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(text).maxLines, 3);
    });

    testWidgets('short text has no More', (tester) async {
      await open(
        tester,
        podcastOf(
          'Alpha',
          description: '<b>Short</b>',
          episodes: [episodeOf('a')],
        ),
      );
      expect(find.text('Short'), findsOneWidget);
      expect(find.text(l10n.podcastAboutMore), findsNothing);
    });

    testWidgets('no description, no About', (tester) async {
      await open(tester, podcastOf('Alpha', episodes: [episodeOf('a')]));
      expect(find.text(l10n.podcastAbout), findsNothing);
    });
  });

  group('filter tabs', () {
    testWidgets('Unplayed is the default and carries its count', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      // fresh, half, stored: not played, not archived.
      expect(find.text(l10n.podcastTabUnplayed(3)), findsOneWidget);
      expect(titles(tester), ['fresh', 'half', 'stored']);
    });

    testWidgets('In progress lists only started, unfinished episodes', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      await tab(tester, 'inProgress');
      expect(titles(tester), ['half']);
    });

    testWidgets('Downloaded lists the completed downloads', (tester) async {
      await open(
        tester,
        _mixed,
        states: _mixedStates,
        downloads: [
          ..._mixedDownloads,
          _download('fresh', DownloadStatus.downloading, bytes: 3),
        ],
      );
      await tab(tester, 'downloaded');
      expect(titles(tester), ['done', 'stored']);
    });

    testWidgets('All lists everything but the archived', (tester) async {
      await open(tester, _mixed, states: _mixedStates);
      await tab(tester, 'all');
      expect(titles(tester), ['fresh', 'half', 'done', 'stored']);
    });

    testWidgets('each tab has its own empty state', (tester) async {
      await open(tester, podcastOf('Alpha'));
      final expected = {
        'unplayed': l10n.podcastEmptyUnplayed,
        'inProgress': l10n.podcastEmptyInProgress,
        'downloaded': l10n.podcastEmptyDownloaded,
        'all': l10n.podcastEmptyAll,
      };
      for (final name in expected.keys) {
        await tab(tester, name);
        expect(find.text(expected[name]!), findsOneWidget, reason: name);
        expect(titles(tester), isEmpty);
      }
      expect(expected.values.toSet(), hasLength(4));
    });

    testWidgets('the tab follows the state: marking played moves the row', (
      tester,
    ) async {
      final o = await open(tester, _mixed, states: _mixedStates);
      await o.states.markPlayed(_feed, 'fresh');
      await tester.pumpAndSettle();
      expect(titles(tester), ['half', 'stored']);
      expect(find.text(l10n.podcastTabUnplayed(2)), findsOneWidget);
    });

    testWidgets('the selected tab is marked selected', (tester) async {
      await open(tester, _mixed, states: _mixedStates);
      final handle = tester.ensureSemantics();
      Matcher selected(bool value) => isSemantics(
        isButton: true,
        isSelected: value,
        hasSelectedState: true,
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('tab-unplayed'))),
        selected(true),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('tab-all'))),
        selected(false),
      );
      handle.dispose();
    });
  });

  group('filter menu', () {
    testWidgets('sort: oldest first and back to newest first', (tester) async {
      await open(tester, _mixed, states: _mixedStates);
      await tester.tap(find.byKey(const ValueKey('episode-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.sortOldestFirst));
      await tester.pumpAndSettle();
      expect(titles(tester), ['stored', 'half', 'fresh']);

      await tester.tap(find.byKey(const ValueKey('episode-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.sortNewestFirst));
      await tester.pumpAndSettle();
      expect(titles(tester), ['fresh', 'half', 'stored']);
    });

    testWidgets('Show archived replaces the tabs with a heading', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      await tester.tap(find.byTooltip(l10n.podcastFilterMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.podcastShowArchived));
      await tester.pumpAndSettle();
      expect(titles(tester), ['gone']);
      expect(find.byKey(const ValueKey('archived-heading')), findsOneWidget);
      expect(find.byKey(const ValueKey('tab-all')), findsNothing);
    });
  });

  group('search', () {
    testWidgets('the episode search is the shared FilledSearchField', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      expect(
        find.descendant(
          of: find.byType(FilledSearchField),
          matching: find.byKey(const ValueKey('episode-search')),
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const ValueKey('episode-search')), 'x');
      await tester.pump();
      // The clear button keeps its own tooltip.
      expect(find.byTooltip(l10n.podcastSearchClear), findsOneWidget);
    });

    testWidgets('filters the rows by title as you type; clear restores', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      await tester.enterText(
        find.byKey(const ValueKey('episode-search')),
        'HAL',
      );
      await tester.pumpAndSettle();
      expect(titles(tester), ['half']);

      await tester.tap(find.byTooltip(l10n.podcastSearchClear));
      await tester.pumpAndSettle();
      expect(titles(tester), ['fresh', 'half', 'stored']);
    });

    testWidgets('searches inside the selected tab and says when nothing '
        'matches', (tester) async {
      await open(tester, _mixed, states: _mixedStates);
      await tester.enterText(
        find.byKey(const ValueKey('episode-search')),
        'done',
      );
      await tester.pumpAndSettle();
      expect(titles(tester), isEmpty);
      expect(find.text(l10n.podcastNoSearchResults), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text(l10n.podcastNoSearchResults),
          matching: find.byType(NoMatchLine),
        ),
        findsOneWidget,
      );

      await tab(tester, 'all');
      expect(titles(tester), ['done']);
    });

    testWidgets('the field has a hint', (tester) async {
      await open(tester, _mixed);
      expect(find.text(l10n.podcastSearchHint), findsOneWidget);
    });
  });

  group('row anatomy', () {
    testWidgets('thumbnail: the episode image, else the podcast cover', (
      tester,
    ) async {
      final cover = Uri.parse('https://img.example.com/cover.png');
      final own = Uri.parse('https://img.example.com/own.png');
      await open(
        tester,
        podcastOf(
          'Alpha',
          imageUrl: cover,
          episodes: [
            episodeOf('with', imageUrl: own),
            episodeOf('without'),
          ],
        ),
      );
      Uri? thumb(String t) =>
          tester.widget<CoverImage>(inRow(t, find.byType(CoverImage))).url;
      expect(thumb('with'), own);
      expect(thumb('without'), cover);
      expect(
        tester.getSize(inRow('with', find.byType(CoverImage))),
        const Size(56, 56),
      );
    });

    testWidgets('the podcast-name prefix is stripped from the title', (
      tester,
    ) async {
      await open(
        tester,
        podcastOf(
          'El hijo del aprendiz de Satanás',
          episodes: [
            episodeOf('El hijo del aprendiz de Satanás 758 - Esencia.'),
            episodeOf('el hijo del aprendiz de satanás'),
          ],
        ),
      );
      expect(titles(tester), [
        '758 - Esencia.',
        'el hijo del aprendiz de satanás',
      ]);
    });

    testWidgets('meta line: date and length; started adds time left and a '
        'bar, only then', (tester) async {
      await open(tester, _mixed, states: _mixedStates);
      expect(find.text('Nov 22, 2026 · 1 h 11 min'), findsOneWidget);
      expect(
        inRow('fresh', find.byType(LinearProgressIndicator)),
        findsNothing,
      );
      expect(inRow('fresh', find.textContaining('left')), findsNothing);

      expect(find.text('Nov 20, 2026 · 1 h 8 min left'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        inRow('half', find.byType(LinearProgressIndicator)),
      );
      expect(bar.value, closeTo(52 / 120, 0.001));
      expect(
        find.descendant(
          of: find.byType(PodcastScreen),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );
    });

    testWidgets('played: muted title and a check in a muted colour, not '
        'amber', (tester) async {
      await open(tester, _mixed, states: _mixedStates);
      await tab(tester, 'all');
      final colors = colorsOf(tester);
      final check = tester.widget<Icon>(
        inRow('done', find.byIcon(Icons.check_circle)),
      );
      expect(check.semanticLabel, l10n.episodePlayed);
      expect(check.color, isNot(colors.ring));
      expect(inRow('fresh', find.byIcon(Icons.check_circle)), findsNothing);
      Color? colorOf(String t) =>
          tester.widget<Text>(inRow(t, find.text(t))).style?.color;
      expect(colorOf('done'), colors.muted);
      expect(colorOf('fresh'), colors.text);
    });

    testWidgets('downloaded: one done glyph, in the download control', (
      tester,
    ) async {
      await open(
        tester,
        _mixed,
        states: _mixedStates,
        downloads: _mixedDownloads,
      );
      final glyph = tester.widget<Icon>(
        inRow('stored', find.byIcon(Icons.download_done)),
      );
      expect(
        find.descendant(
          of: inRow('stored', find.byType(DownloadControl)),
          matching: find.byIcon(Icons.download_done),
        ),
        findsOneWidget,
      );
      expect(glyph.semanticLabel, l10n.episodeDownloadedSize('188.0 MB'));
      expect(inRow('fresh', find.byIcon(Icons.download_done)), findsNothing);
    });

    testWidgets('no per-row ⋯ menu; every idle row has a download button', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      expect(find.byTooltip(l10n.episodeOptions), findsNothing);
      expect(inRow('fresh', find.byTooltip(l10n.episodeDownload)), findsOne);
      expect(find.byTooltip(l10n.episodeDownload), findsNWidgets(3));
    });
  });

  group('play control', () {
    testWidgets('one per row, outlined in the text colour, never amber', (
      tester,
    ) async {
      await open(tester, _mixed, states: _mixedStates);
      final colors = colorsOf(tester);
      for (final t in ['fresh', 'half', 'stored']) {
        expect(find.byKey(ValueKey('play-$t')), findsOneWidget);
        expect(inRow(t, find.byIcon(Icons.play_arrow)), findsOneWidget);
        final box = playCircle(tester, t);
        expect(box.color, isNull, reason: t);
        expect((box.border! as Border).top.color, colors.text, reason: t);
      }
    });

    testWidgets('the control plays; the row opens the detail', (tester) async {
      final taps = <String>[];
      await open(tester, _mixed, onTap: (p, e) => taps.add(e.guid));
      await tester.tap(find.byKey(const ValueKey('play-half')));
      await tester.pump();
      await tester.tap(find.text('fresh'));
      await tester.pumpAndSettle();
      expect(taps, ['half']);
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });

    testWidgets('amber fill and pause only for the playing episode; tapping '
        'it pauses', (tester) async {
      final o = await open(tester, _mixed);
      o.player.emit(
        PlaybackState(
          podcast: _mixed,
          episode: _mixed.episodes[1],
          playing: true,
        ),
      );
      await tester.pumpAndSettle();
      final colors = colorsOf(tester);
      expect(playCircle(tester, 'half').color, colors.ring);
      expect(inRow('half', find.byIcon(Icons.pause)), findsOneWidget);
      expect(playCircle(tester, 'fresh').color, isNull);
      expect(playCircle(tester, 'stored').color, isNull);
      expect(inRow('fresh', find.byIcon(Icons.pause)), findsNothing);

      await tester.tap(find.byKey(const ValueKey('play-half')));
      await tester.pump();
      expect(o.player.pauseCalls, 1);
    });
  });

  group('row menu (long press)', () {
    testWidgets('a right-click opens the same menu, at the pointer', (
      tester,
    ) async {
      await open(tester, _mixed);
      final at = tester.getTopLeft(row('fresh')) + const Offset(120, 20);
      await tester.tapAt(at, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeDownload), findsOneWidget);
      expect(find.text(l10n.episodeMenuMarkPlayed), findsOneWidget);
      expect(find.text(l10n.episodeMenuPlayNext), findsOneWidget);
      expect(
        tester
            .getTopLeft(find.byWidgetPredicate((w) => w is PopupMenuItem).first)
            .dx,
        closeTo(at.dx, 1),
      );
    });

    testWidgets('a long press still opens the menu', (tester) async {
      await open(tester, _mixed);
      await longPress(tester, 'fresh');
      expect(find.text(l10n.episodeDownload), findsOneWidget);
      expect(find.text(l10n.episodeMenuPlayNext), findsOneWidget);
    });

    testWidgets('Download requests the download', (tester) async {
      final o = await open(tester, _mixed);
      await longPress(tester, 'fresh');
      await tester.tap(find.text(l10n.episodeDownload));
      // Not pumpAndSettle: the queued download's ring animates for ever.
      await tester.pump(const Duration(milliseconds: 300));
      expect(o.downloads.enqueueCalls.single.$2.guid, 'fresh');
    });

    testWidgets('Mark as played, and not offered for a played episode', (
      tester,
    ) async {
      final o = await open(tester, _mixed, states: _mixedStates);
      await longPress(tester, 'fresh');
      await tester.tap(find.text(l10n.episodeMenuMarkPlayed));
      await tester.pumpAndSettle();
      expect(o.states.markPlayedCalls, [(_feed, 'fresh')]);

      await tab(tester, 'all');
      await longPress(tester, 'done');
      expect(find.text(l10n.episodeMenuMarkPlayed), findsNothing);
    });

    testWidgets('Archive hides the episode', (tester) async {
      final o = await open(tester, _mixed);
      await longPress(tester, 'fresh');
      await tester.tap(find.text(l10n.episodeMenuArchive));
      await tester.pumpAndSettle();
      expect(o.states.archiveCalls, [(_feed, 'fresh')]);
      expect(titles(tester), isNot(contains('fresh')));
    });

    testWidgets('Play next and Add to end queue the episode', (tester) async {
      final o = await open(tester, _mixed);
      await longPress(tester, 'fresh');
      await tester.tap(find.text(l10n.episodeMenuAddLast));
      await tester.pumpAndSettle();
      await longPress(tester, 'half');
      await tester.tap(find.text(l10n.episodeMenuPlayNext));
      await tester.pumpAndSettle();
      expect(o.queue.current.map((e) => e.episode.guid), ['half', 'fresh']);
    });

    testWidgets('Delete download appears only for a downloaded episode', (
      tester,
    ) async {
      final o = await open(tester, _mixed, downloads: _mixedDownloads);
      await longPress(tester, 'fresh');
      expect(find.text(l10n.episodeMenuDeleteDownload), findsNothing);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await longPress(tester, 'stored');
      expect(find.text(l10n.episodeDownload), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuDeleteDownload));
      await tester.pumpAndSettle();
      expect(o.downloads.deleteCalls.single.$2, 'stored');
    });
  });

  testWidgets('the swipe still archives, with Undo', (tester) async {
    final o = await open(tester, _mixed, states: _mixedStates);
    await tester.drag(find.text('fresh'), const Offset(-800, 0));
    await tester.pumpAndSettle();
    expect(o.states.archiveCalls, [(_feed, 'fresh')]);
    expect(titles(tester), ['half', 'stored']);
    await tester.tap(find.text(l10n.episodeArchivedUndo));
    await tester.pumpAndSettle();
    expect(titles(tester), ['fresh', 'half', 'stored']);
  });

  test('strings follow the locale (es, ca)', () {
    for (final code in ['es', 'ca']) {
      final loc = lookupAppLocalizations(Locale(code));
      expect(loc.podcastEpisodeCount(1), isNot(loc.podcastEpisodeCount(2)));
      expect(loc.podcastTabUnplayed(3), contains('3'));
      for (final pair in [
        (loc.podcastTabInProgress, l10n.podcastTabInProgress),
        (loc.podcastSearchHint, l10n.podcastSearchHint),
        (loc.podcastEmptyUnplayed, l10n.podcastEmptyUnplayed),
        (loc.sortOldestFirst, l10n.sortOldestFirst),
        (loc.podcastAboutMore, l10n.podcastAboutMore),
      ]) {
        expect(pair.$1, isNot(pair.$2), reason: code);
      }
    }
  });

  group('device findings (T4g follow-up)', () {
    // The test font (Ahem) is far wider than a real one: load Roboto from the
    // SDK next to the test runner so "fits at 390 pt" measures real text.
    setUpAll(() async {
      var dir = File(Platform.resolvedExecutable).parent;
      while (!Directory('${dir.path}/material_fonts').existsSync()) {
        if (dir.parent.path == dir.path) fail('Roboto not found in the SDK');
        dir = dir.parent;
      }
      final loader = FontLoader('Roboto');
      for (final w in ['Regular', 'Medium', 'Bold']) {
        loader.addFont(
          File('${dir.path}/material_fonts/Roboto-$w.ttf')
              .readAsBytes()
              .then((b) => ByteData.sublistView(b)),
        );
      }
      await loader.load();
    });

    Future<void> openAt(
      WidgetTester tester,
      double width, {
      String locale = 'en',
    }) async {
      tester.view.physicalSize =
          Size(width, 844) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      final podcast = podcastOf(
        'Alpha',
        episodes: [
          for (var i = 0; i < 760; i++)
            episodeOf('e$i', publishedAt: DateTime.utc(2026, 1, 1 + i % 28)),
        ],
      );
      await pumpApp(tester, FakePodcastRepository([podcast]), locale: locale);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
    }

    ScrollPosition tabScroll(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('episode-tabs')),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('all four tabs fit at 390 pt ($locale)', (tester) async {
        await openAt(tester, 390, locale: locale);
        expect(tabScroll(tester).maxScrollExtent, 0);
        final menu = tester.getRect(
          find.byKey(const ValueKey('episode-filter-menu')),
        );
        for (final f in EpisodeFilter.values) {
          final r = tester.getRect(find.byKey(ValueKey('tab-${f.name}')));
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(menu.left), reason: f.name);
        }
        expect(find.byKey(const ValueKey('tabs-fade')), findsNothing);
      });
    }

    testWidgets('at 320 pt the tabs scroll and a fade says there is more', (
      tester,
    ) async {
      await openAt(tester, 320, locale: 'es');
      expect(tabScroll(tester).maxScrollExtent, greaterThan(0));
      expect(find.byKey(const ValueKey('tabs-fade')), findsOneWidget);
      tabScroll(tester).jumpTo(tabScroll(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tabs-fade')), findsNothing);
    });

    testWidgets('settings and filter menu use different icons', (tester) async {
      await openAt(tester, 390);
      Icon iconOf(String key) => tester.widget<Icon>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Icon),
        ),
      );
      expect(iconOf('podcast-settings').icon, Icons.settings_outlined);
      expect(iconOf('episode-filter-menu').icon, Icons.filter_list);
      expect(find.byTooltip(l10n.podcastMenuSettings), findsOneWidget);
      expect(find.byTooltip(l10n.podcastFilterMenu), findsOneWidget);
    });

    testWidgets('search icon sits next to the hint, on the same line', (
      tester,
    ) async {
      await openAt(tester, 390);
      final field = find.byKey(const ValueKey('episode-search'));
      final icon = tester.getRect(
        find.descendant(of: field, matching: find.byIcon(Icons.search)),
      );
      final hint = tester.getRect(find.text(l10n.podcastSearchHint));
      expect(hint.left - icon.right, lessThanOrEqualTo(12));
      expect(hint.center.dy, closeTo(icon.center.dy, 1));
      expect(icon.left, lessThanOrEqualTo(BhcSpacing.edge + 16 + 1));
    });

    testWidgets('the header decodes entities in title and author', (
      tester,
    ) async {
      final podcast = podcastOf(
        'Caf&eacute; &amp; Co',
        author: 'Mar&iacute;a &ntilde;',
      );
      await pumpApp(tester, FakePodcastRepository([podcast]));
      await tester.tap(libraryPodcast('Caf&eacute; &amp; Co'));
      await tester.pumpAndSettle();
      expect(find.text('Café & Co'), findsWidgets);
      expect(find.text('María ñ'), findsOneWidget);
      expect(find.textContaining('&eacute;'), findsNothing);
      expect(find.textContaining('&amp;'), findsNothing);
    });
  });

  group('app bar title', () {
    final long = podcastOf(
      'Alpha',
      episodes: [for (var i = 0; i < 30; i++) episodeOf('ep$i')],
    );
    final inBar = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('Alpha'),
    );

    testWidgets('is empty while the cover header is visible', (tester) async {
      await open(tester, long);
      expect(inBar, findsNothing);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('shows the podcast title once the header scrolls away, and '
        'hides it again on return', (tester) async {
      await open(tester, long);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(inBar, findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 1500));
      await tester.pumpAndSettle();
      expect(inBar, findsNothing);
    });

    testWidgets('selection mode keeps its own app bar', (tester) async {
      await open(tester, long);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.episodeSelect));
      await tester.pumpAndSettle();
      expect(inBar, findsNothing);
    });
  });
}
