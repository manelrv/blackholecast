import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/home/new_episodes.dart';
import 'package:blackholecast/ui/podcast/episode_row.dart';
import 'package:blackholecast/ui/widgets/download_control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
final es = lookupAppLocalizations(const Locale('es'));

final alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('E1', publishedAt: DateTime.utc(2026, 11, 22)),
    episodeOf('E2', publishedAt: DateTime.utc(2026, 11, 21)),
  ],
);

EpisodeDownload download(String guid, DownloadStatus status) => EpisodeDownload(
  feedUrl: alpha.feedUrl,
  guid: guid,
  status: status,
  bytes: status == DownloadStatus.downloaded ? 10 : 0,
  totalBytes: 10,
  createdAt: DateTime.utc(2026, 5, 1),
);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<({FakeDownloadManager manager, FakeEpisodePlayer player})> open(
  WidgetTester tester, {
  List<EpisodeDownload> downloads = const [],
  String locale = 'en',
  double? width,
}) async {
  if (width != null) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 1000);
    addTearDown(tester.view.reset);
  }
  final manager = FakeDownloadManager(downloads);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    downloads: manager,
    player: player,
    locale: locale,
  );
  await tester.tap(libraryPodcast('Alpha'));
  await settle(tester);
  return (manager: manager, player: player);
}

Finder row(String title) => find.widgetWithText(ListTile, title);
Finder inRow(String title, Finder f) =>
    find.descendant(of: row(title), matching: f);
Finder control(String title) => inRow(title, find.byType(DownloadControl));
Finder slot(String title) =>
    inRow(title, find.byKey(ValueKey('download-slot-$title')));
Finder play(String title) => find.byKey(ValueKey('play-$title'));

void main() {
  testWidgets('DownloadControl alone keeps its own size (detail, Downloads)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: DownloadControl(
              download: download('E1', DownloadStatus.downloading),
              onDownload: () {},
              onCancel: () {},
              onRetry: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(DownloadControl)), const Size(40, 40));
  });

  group('narrow row', () {
    testWidgets('idle: the control sits right before Play and starts the '
        'download', (tester) async {
      final env = await open(tester);
      expect(control('E1'), findsOneWidget);
      final c = tester.getRect(slot('E1'));
      final p = tester.getRect(play('E1'));
      expect(c.right, lessThanOrEqualTo(p.left));
      expect(c.center.dy, closeTo(p.center.dy, 1));

      await tester.tap(inRow('E1', find.byTooltip(l10n.episodeDownload)));
      await settle(tester);

      expect(env.manager.enqueueCalls, hasLength(1));
      expect(env.manager.enqueueCalls.single.$1.feedUrl, alpha.feedUrl);
      expect(env.manager.enqueueCalls.single.$2.guid, 'E1');
      expect(find.byType(EpisodeDetailScreen), findsNothing);
      // The row follows the manager: queued, still before Play.
      expect(
        inRow('E1', find.byTooltip(l10n.episodeDownloadCancel)),
        findsOneWidget,
      );
      expect(env.manager.enqueueCalls.map((c) => c.$2.guid), isNot(['E2']));
    });

    testWidgets('the idle button is 44 x 44 and labelled in Spanish', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester, locale: 'es');
      expect(tester.getSize(slot('E1')), const Size(44, 44));
      // The tooltip is the button's accessible name.
      final data = tester
          .getSemantics(inRow('E1', find.byType(IconButton)))
          .getSemanticsData();
      expect(data.tooltip, es.episodeDownload);
      handle.dispose();
    });

    for (final status in [
      DownloadStatus.queued,
      DownloadStatus.downloading,
      DownloadStatus.paused,
      DownloadStatus.failed,
      DownloadStatus.downloaded,
    ]) {
      testWidgets('$status: the control is before Play, 44 wide', (
        tester,
      ) async {
        await open(tester, downloads: [download('E1', status)]);
        expect(control('E1'), findsOneWidget);
        final c = tester.getRect(slot('E1'));
        expect(c.size, const Size(44, 44));
        expect(
          tester.getRect(control('E1')).center,
          offsetMoreOrLessEquals(c.center),
        );
        expect(c.right, lessThanOrEqualTo(tester.getRect(play('E1')).left));
      });
    }

    testWidgets('downloaded: one done icon, in the control, not tappable', (
      tester,
    ) async {
      final env = await open(
        tester,
        downloads: [download('E1', DownloadStatus.downloaded)],
      );
      expect(inRow('E1', find.byIcon(Icons.download_done)), findsOneWidget);
      expect(
        find.descendant(
          of: control('E1'),
          matching: find.byIcon(Icons.download_done),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: control('E1'), matching: find.byType(IconButton)),
        findsNothing,
      );
      await tester.tap(control('E1'), warnIfMissed: false);
      await settle(tester);
      expect(env.manager.enqueueCalls, isEmpty);
    });

    testWidgets('selection mode: no Play and no download control', (
      tester,
    ) async {
      await open(tester, downloads: [download('E2', DownloadStatus.queued)]);
      await tester.longPress(row('E1'));
      await settle(tester);
      await tester.tap(find.text(l10n.episodeSelect));
      await settle(tester);
      expect(find.byType(DownloadControl), findsNothing);
      expect(find.byType(PlayControl), findsNothing);
    });

    testWidgets('Play and the row tap still work next to the control', (
      tester,
    ) async {
      final env = await open(tester);
      await tester.tap(play('E1'));
      await tester.pump();
      expect(env.player.playCalls.single.$2.guid, 'E1');
      expect(env.manager.enqueueCalls, isEmpty);

      await tester.tap(find.text('E2'));
      await settle(tester);
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });
  });

  group('table layout', () {
    testWidgets('the control has its own 44 px column before Play, in every '
        'state, and the header has a matching spacer', (tester) async {
      await open(
        tester,
        width: 1400,
        downloads: [download('E2', DownloadStatus.downloading)],
      );
      final header = find.byKey(const ValueKey('episode-table-header'));
      final spacers = find.descendant(
        of: header,
        matching: find.byWidgetPredicate((w) => w is SizedBox && w.width == 44),
      );
      expect(spacers, findsNWidgets(2));

      for (final (title, day) in [('E1', 22), ('E2', 21)]) {
        final c = tester.getRect(slot(title));
        final p = tester.getRect(play(title));
        expect(c.width, 44);
        expect(c.right, p.left);
        final length = tester.getRect(
          inRow(
            title,
            find.text(l10n.episodeDate(DateTime.utc(2026, 11, day))),
          ),
        );
        // The control is in the trailing columns, not in the subtitle.
        expect(c.left, greaterThanOrEqualTo(length.right));
      }
      // Columns align between rows.
      expect(tester.getRect(slot('E1')).left, tester.getRect(slot('E2')).left);
    });

    testWidgets('idle tap starts the download in the table', (tester) async {
      final env = await open(tester, width: 1400);
      await tester.tap(inRow('E1', find.byTooltip(l10n.episodeDownload)));
      await settle(tester);
      expect(env.manager.enqueueCalls.single.$2.guid, 'E1');
    });
  });

  group('Home › New episodes', () {
    testWidgets(
      'NewEpisodeRow has the download control before the play button',
      (tester) async {
        final now = DateTime(2026, 5, 10, 12);
        final fresh = podcastOf(
          'Fresh',
          episodes: [episodeOf('N1', publishedAt: DateTime(2026, 5, 10, 9))],
        );
        final manager = FakeDownloadManager();
        await pumpApp(
          tester,
          FakePodcastRepository([fresh]),
          tab: ShellTab.home,
          downloads: manager,
          overrides: [homeClockProvider.overrideWithValue(() => now)],
        );
        await settle(tester);
        final newRow = find.byType(NewEpisodeRow);
        final c = find.descendant(
          of: newRow,
          matching: find.byTooltip(l10n.episodeDownload),
        );
        final q = find.descendant(
          of: newRow,
          matching: find.byKey(const ValueKey('play-N1')),
        );
        expect(c, findsOneWidget);
        expect(
          tester.getRect(c).right,
          lessThanOrEqualTo(tester.getRect(q).left),
        );
        await tester.tap(c);
        await settle(tester);
        expect(manager.enqueueCalls.single.$2.guid, 'N1');
        expect(find.byType(EpisodeDetailScreen), findsNothing);
      },
    );
  });
}
