import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/widgets/screen_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_transcripts.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final alpha = podcastOf(
  'Alpha',
  episodes: [episodeOf('A1'), episodeOf('A2'), episodeOf('A3')],
);
final bravo = podcastOf('Bravo', episodes: [episodeOf('B1')]);
final aardvark = podcastOf('Aardvark', episodes: [episodeOf('V1')]);

EpisodeDownload dl(
  Podcast podcast,
  String guid,
  DownloadStatus status, {
  int bytes = 0,
  int? total,
  DownloadFailure? failure,
  int minute = 0,
}) => EpisodeDownload(
  feedUrl: podcast.feedUrl,
  guid: guid,
  status: status,
  bytes: bytes,
  totalBytes: total,
  failure: failure,
  createdAt: DateTime.utc(2026, 5, 1, 10, minute),
);

Future<({FakeDownloadManager manager, FakeEpisodePlayer player})> open(
  WidgetTester tester, {
  List<EpisodeDownload> downloads = const [],
  List<Podcast>? podcasts,
  String locale = 'en',
  bool onDevice = false,
  FakeEpisodeTranscripts? transcripts,
}) async {
  final manager = FakeDownloadManager(downloads);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository(podcasts ?? [alpha, bravo, aardvark]),
    downloads: manager,
    player: player,
    locale: locale,
    transcripts: transcripts,
    overrides: [
      // Fuchsia has no platform services: no on-device transcription and no
      // header bar over the screen (Windows has both since slice W1).
      platformServicesProvider.overrideWithValue(
        platformServicesFor(
          onDevice ? TargetPlatform.iOS : TargetPlatform.fuchsia,
        ),
      ),
    ],
  );
  await openHomeActivity(tester, 'downloads');
  return (manager: manager, player: player);
}

/// Lets the UI catch up. Not `pumpAndSettle`: an indeterminate ring animates
/// forever.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Finder row(String title) => find.widgetWithText(ListTile, title);

double top(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

void main() {
  testWidgets('Home has a downloads tile', (tester) async {
    await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
    await openTab(tester, ShellTab.home);
    expect(
      find.byKey(const ValueKey('home-activity-downloads')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.download), findsOneWidget);
    await openHomeActivity(tester, 'downloads');
    expect(find.byType(AppBar), findsNothing);
    expect(
      find.widgetWithText(ScreenHeader, l10n.downloadsTitle),
      findsOneWidget,
    );
    expect(find.byType(BackButton), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
  });

  group('empty', () {
    testWidgets('shows the empty state and no delete all', (tester) async {
      await open(tester);
      expect(find.text(l10n.downloadsEmpty), findsOneWidget);
      expect(find.text(l10n.downloadsEmptyHint), findsOneWidget);
      expect(find.byTooltip(l10n.downloadsDeleteAll), findsNothing);
      expect(find.textContaining('Space used'), findsNothing);
    });

    testWidgets('a download that arrives replaces the empty state', (
      tester,
    ) async {
      final s = await open(tester);
      s.manager.seed(dl(alpha, 'A1', DownloadStatus.queued));
      await settle(tester);
      expect(find.text(l10n.downloadsEmpty), findsNothing);
      expect(row('A1'), findsOneWidget);
    });
  });

  group('list', () {
    final downloads = [
      dl(
        alpha,
        'A1',
        DownloadStatus.downloaded,
        bytes: 12500000,
        total: 12500000,
        minute: 1,
      ),
      dl(
        alpha,
        'A2',
        DownloadStatus.downloading,
        bytes: 400,
        total: 1000,
        minute: 2,
      ),
      dl(
        bravo,
        'B1',
        DownloadStatus.failed,
        failure: DownloadFailure.server,
        minute: 3,
      ),
      dl(
        aardvark,
        'V1',
        DownloadStatus.downloaded,
        bytes: 2000000,
        total: 2000000,
        minute: 4,
      ),
    ];

    testWidgets('groups by podcast, podcasts with unfinished ones first', (
      tester,
    ) async {
      await open(tester, downloads: downloads);
      final headers = ['Alpha', 'Bravo', 'Aardvark'];
      final tops = [for (final h in headers) top(tester, find.text(h))];
      expect(tops, orderedEquals([...tops]..sort()));
      // Episodes sit under their own podcast.
      expect(top(tester, row('A2')), greaterThan(tops[0]));
      expect(top(tester, row('A2')), lessThan(tops[1]));
      expect(top(tester, row('B1')), greaterThan(tops[1]));
      expect(top(tester, row('B1')), lessThan(tops[2]));
      expect(top(tester, row('V1')), greaterThan(tops[2]));
    });

    testWidgets('in a podcast the unfinished ones come first', (tester) async {
      await open(tester, downloads: downloads);
      expect(top(tester, row('A2')), lessThan(top(tester, row('A1'))));
    });

    testWidgets('each state shows its detail', (tester) async {
      await open(
        tester,
        downloads: [
          ...downloads,
          dl(alpha, 'A3', DownloadStatus.paused, minute: 5),
          dl(bravo, 'B2', DownloadStatus.queued, minute: 6),
        ],
        podcasts: [
          alpha,
          podcastOf('Bravo', episodes: [episodeOf('B1'), episodeOf('B2')]),
          aardvark,
        ],
      );
      expect(find.text('12.5 MB'), findsOneWidget);
      expect(find.text(l10n.episodeDownloadProgress(40)), findsOneWidget);
      expect(find.text(l10n.episodeDownloadPaused), findsOneWidget);
      expect(find.text(l10n.episodeDownloadQueued), findsOneWidget);
      expect(
        find.text(l10n.downloadFailedReason(l10n.downloadFailureServer)),
        findsOneWidget,
      );
    });

    testWidgets('shows the total space used by downloaded episodes', (
      tester,
    ) async {
      await open(tester, downloads: downloads);
      expect(find.text(l10n.downloadsTotalSize('14.5 MB')), findsOneWidget);
    });

    testWidgets('formats the total with the locale (es)', (tester) async {
      final es = lookupAppLocalizations(const Locale('es'));
      await open(
        tester,
        locale: 'es',
        downloads: [
          dl(
            alpha,
            'A1',
            DownloadStatus.downloaded,
            bytes: 1200000000,
            total: 1200000000,
          ),
        ],
      );
      expect(find.text(es.downloadsTotalSize('1,2 GB')), findsOneWidget);
      expect(find.text('1,2 GB'), findsOneWidget);
    });

    testWidgets('a deleted download leaves and the total follows', (
      tester,
    ) async {
      final s = await open(tester, downloads: downloads);
      await tester.tap(
        find.descendant(
          of: row('A1'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.episodeMenuDeleteDownload));
      await settle(tester);
      expect(s.manager.deleteCalls.single.$2, 'A1');
      expect(row('A1'), findsNothing);
      expect(find.text(l10n.downloadsTotalSize('2.0 MB')), findsOneWidget);
    });
  });

  testWidgets('a long press and a right-click open the episode actions', (
    tester,
  ) async {
    await open(
      tester,
      downloads: [
        dl(alpha, 'A1', DownloadStatus.downloaded, bytes: 10, total: 10),
      ],
    );
    for (final secondary in [false, true]) {
      if (secondary) {
        await tester.tap(row('A1'), buttons: kSecondaryButton);
      } else {
        await tester.longPress(row('A1'));
      }
      await settle(tester);
      for (final label in [
        l10n.episodeMenuDeleteDownload,
        l10n.episodeMenuMarkPlayed,
        l10n.episodeMenuPlayNext,
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$secondary $label');
      }
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      expect(find.text(l10n.episodeMenuMarkPlayed), findsNothing);
    }
  });

  group('Transcribe in the row menu', () {
    final downloads = [
      dl(alpha, 'A1', DownloadStatus.downloaded, bytes: 10, total: 10),
    ];

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(
        find.descendant(
          of: row('A1'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
      );
      await settle(tester);
    }

    testWidgets('offered when the episode has no transcript', (tester) async {
      await open(tester, downloads: downloads, onDevice: true);
      await openMenu(tester);
      expect(find.text(l10n.episodeMenuDeleteDownload), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsOneWidget);
    });

    testWidgets('hidden without on-device transcription', (tester) async {
      await open(tester, downloads: downloads);
      await openMenu(tester);
      expect(find.text(l10n.episodeMenuDeleteDownload), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
    });

    testWidgets('hidden when a transcript exists', (tester) async {
      await open(
        tester,
        downloads: downloads,
        onDevice: true,
        transcripts: FakeEpisodeTranscripts()
          ..generated['A1'] = [
            const TranscriptSegment(start: Duration.zero, text: 'Hi'),
          ],
      );
      await settle(tester);
      await openMenu(tester);
      expect(find.text(l10n.episodeMenuDeleteDownload), findsOneWidget);
      expect(find.text(l10n.transcribeEpisodeAction), findsNothing);
    });
  });

  group('actions', () {
    final downloads = [
      dl(alpha, 'A1', DownloadStatus.downloaded, bytes: 10, total: 10),
      dl(
        alpha,
        'A2',
        DownloadStatus.downloading,
        bytes: 400,
        total: 1000,
        minute: 1,
      ),
      dl(
        alpha,
        'A3',
        DownloadStatus.failed,
        failure: DownloadFailure.network,
        minute: 2,
      ),
    ];

    testWidgets('tapping a row opens its detail, plays nothing', (
      tester,
    ) async {
      final s = await open(tester, downloads: downloads);
      await tester.tap(row('A1'));
      await settle(tester);
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(
        tester
            .widget<EpisodeDetailScreen>(find.byType(EpisodeDetailScreen))
            .episode
            .guid,
        'A1',
      );
      expect(s.player.playCalls, isEmpty);
    });

    testWidgets('the menu labels: Details strings per locale', (tester) async {
      for (final (code, text) in [
        ('en', 'Details'),
        ('es', 'Detalles'),
        ('ca', 'Detalls'),
      ]) {
        expect(lookupAppLocalizations(Locale(code)).episodeMenuDetails, text);
      }
    });

    testWidgets('swiping a row deletes its download', (tester) async {
      final s = await open(tester, downloads: downloads);
      await tester.drag(row('A1'), const Offset(-600, 0));
      await settle(tester);
      expect(s.manager.deleteCalls.single.$2, 'A1');
      expect(row('A1'), findsNothing);
      expect(row('A2'), findsOneWidget);
    });

    testWidgets('the menu deletes an unfinished download too', (tester) async {
      final s = await open(tester, downloads: downloads);
      await tester.tap(
        find.descendant(
          of: row('A2'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.episodeMenuDeleteDownload));
      await settle(tester);
      expect(s.manager.deleteCalls.single.$2, 'A2');
      expect(row('A2'), findsNothing);
    });

    testWidgets('an unfinished row can be cancelled, a failed one retried', (
      tester,
    ) async {
      final s = await open(tester, downloads: downloads);
      await tester.tap(
        find.descendant(
          of: row('A2'),
          matching: find.byTooltip(l10n.episodeDownloadCancel),
        ),
      );
      await settle(tester);
      expect(s.manager.cancelCalls.single.$2, 'A2');
      expect(row('A2'), findsNothing);

      await tester.tap(
        find.descendant(
          of: row('A3'),
          matching: find.byTooltip(l10n.episodeDownloadRetry),
        ),
      );
      await settle(tester);
      expect(s.manager.retryCalls.single.$2, 'A3');
      expect(find.text(l10n.episodeDownloadQueued), findsOneWidget);
    });

    testWidgets('an episode kept after it left the feed opens its detail', (
      tester,
    ) async {
      // The library keeps the stored episode of a download when a refresh
      // drops it from the feed, so the row resolves and opens.
      final kept = podcastOf(
        'Alpha',
        episodes: [episodeOf('A1'), episodeOf('old')],
      );
      final s = await open(
        tester,
        podcasts: [kept],
        downloads: [
          dl(kept, 'old', DownloadStatus.downloaded, bytes: 10, total: 10),
        ],
      );
      expect(find.text(l10n.downloadsUnknownEpisode), findsNothing);
      await tester.tap(row('old'));
      await settle(tester);
      final detail = tester.widget<EpisodeDetailScreen>(
        find.byType(EpisodeDetailScreen),
      );
      expect(detail.episode.guid, 'old');
      expect(detail.podcast.feedUrl, kept.feedUrl);
      expect(s.player.playCalls, isEmpty);
    });

    testWidgets('a download whose episode is no longer stored is delete-only', (
      tester,
    ) async {
      final s = await open(
        tester,
        downloads: [
          dl(alpha, 'gone', DownloadStatus.downloaded, bytes: 10, total: 10),
        ],
      );
      expect(find.text(l10n.downloadsUnknownEpisode), findsOneWidget);
      await tester.tap(find.text(l10n.downloadsUnknownEpisode));
      await settle(tester);
      expect(s.player.playCalls, isEmpty);
      await tester.drag(
        find.text(l10n.downloadsUnknownEpisode),
        const Offset(-600, 0),
      );
      await settle(tester);
      expect(s.manager.deleteCalls.single.$2, 'gone');
    });

    testWidgets('a podcast that is not subscribed is shown as unknown', (
      tester,
    ) async {
      // Another podcast is followed (Home hides its activity with none).
      await open(
        tester,
        podcasts: [podcastOf('Other')],
        downloads: [
          dl(alpha, 'A1', DownloadStatus.downloaded, bytes: 10, total: 10),
        ],
      );
      expect(find.text(l10n.downloadsUnknownPodcast), findsOneWidget);
    });
  });

  group('delete all', () {
    final downloads = [
      dl(alpha, 'A1', DownloadStatus.downloaded, bytes: 10, total: 10),
      dl(
        alpha,
        'A2',
        DownloadStatus.downloading,
        bytes: 4,
        total: 10,
        minute: 1,
      ),
      dl(bravo, 'B1', DownloadStatus.failed, minute: 2),
    ];

    testWidgets('asks first, and cancelling deletes nothing', (tester) async {
      final s = await open(tester, downloads: downloads);
      await tester.tap(find.byTooltip(l10n.downloadsDeleteAll));
      await settle(tester);
      expect(find.text(l10n.downloadsDeleteAllTitle), findsOneWidget);
      expect(find.text(l10n.downloadsDeleteAllBody(3)), findsOneWidget);
      expect(s.manager.deleteAllCalls, 0);

      await tester.tap(find.text(l10n.dialogCancel));
      await settle(tester);
      expect(s.manager.deleteAllCalls, 0);
      expect(row('A1'), findsOneWidget);
    });

    testWidgets('confirming deletes everything and shows the empty state', (
      tester,
    ) async {
      final s = await open(tester, downloads: downloads);
      await tester.tap(find.byTooltip(l10n.downloadsDeleteAll));
      await settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.downloadsDeleteAll),
        ),
      );
      await settle(tester);
      expect(s.manager.deleteAllCalls, 1);
      expect(find.text(l10n.downloadsEmpty), findsOneWidget);
    });

    testWidgets('the dialog counts with the plural of the locale', (
      tester,
    ) async {
      await open(tester, downloads: [downloads.first]);
      await tester.tap(find.byTooltip(l10n.downloadsDeleteAll));
      await settle(tester);
      expect(find.text(l10n.downloadsDeleteAllBody(1)), findsOneWidget);
      expect(
        l10n.downloadsDeleteAllBody(1),
        isNot(l10n.downloadsDeleteAllBody(2)),
      );
    });
  });

  group('localization', () {
    for (final code in ['es', 'ca']) {
      testWidgets('strings and plurals follow the locale ($code)', (
        tester,
      ) async {
        final loc = lookupAppLocalizations(Locale(code));
        await open(
          tester,
          locale: code,
          downloads: [
            dl(alpha, 'A1', DownloadStatus.downloaded, bytes: 10, total: 10),
            dl(alpha, 'A2', DownloadStatus.paused, minute: 1),
          ],
        );
        expect(
          find.widgetWithText(ScreenHeader, loc.downloadsTitle),
          findsOneWidget,
        );
        expect(find.text(loc.episodeDownloadPaused), findsOneWidget);
        await tester.tap(find.byTooltip(loc.downloadsDeleteAll));
        await settle(tester);
        expect(find.text(loc.downloadsDeleteAllTitle), findsOneWidget);
        expect(find.text(loc.downloadsDeleteAllBody(2)), findsOneWidget);
        expect(
          loc.downloadsDeleteAllBody(1),
          isNot(loc.downloadsDeleteAllBody(2)),
        );
        expect(loc.downloadsTitle, isNot(l10n.downloadsTitle));
        expect(loc.downloadsEmpty, isNot(l10n.downloadsEmpty));
      });
    }
  });

  testWidgets('fits a 320-point-wide screen', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final long = podcastOf(
      'A podcast with a really long title that must wrap',
      episodes: [
        Episode(
          guid: 'L1',
          title: 'An episode with a really long title that must wrap too',
          enclosure: Enclosure(url: Uri.parse('https://x.test/l.mp3')),
        ),
        Episode(
          guid: 'L2',
          title: 'Another long episode title for the failed row',
          enclosure: Enclosure(url: Uri.parse('https://x.test/m.mp3')),
        ),
      ],
    );
    await open(
      tester,
      podcasts: [long],
      downloads: [
        dl(
          long,
          'L1',
          DownloadStatus.downloaded,
          bytes: 1234567890,
          total: 1234567890,
        ),
        dl(
          long,
          'L2',
          DownloadStatus.failed,
          failure: DownloadFailure.storage,
          minute: 1,
        ),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(find.byTooltip(l10n.downloadsDeleteAll), findsOneWidget);
  });
}
