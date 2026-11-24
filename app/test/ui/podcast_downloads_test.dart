import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final alpha = podcastOf('Alpha', episodes: [episodeOf('E1'), episodeOf('E2')]);

EpisodeDownload download(
  String guid,
  DownloadStatus status, {
  int bytes = 0,
  int? total,
  DownloadFailure? failure,
}) => EpisodeDownload(
  feedUrl: alpha.feedUrl,
  guid: guid,
  status: status,
  bytes: bytes,
  totalBytes: total,
  failure: failure,
  createdAt: DateTime.utc(2026, 5, 1),
);

Future<FakeDownloadManager> open(
  WidgetTester tester, {
  List<EpisodeDownload> downloads = const [],
  String locale = 'en',
  FakeQueueRepository? queue,
  FakeEpisodeStateRepository? states,
}) async {
  final manager = FakeDownloadManager(downloads);
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    downloads: manager,
    locale: locale,
    queue: queue,
    episodeStates: states,
  );
  await tester.tap(libraryPodcast('Alpha'));
  await settle(tester);
  return manager;
}

Finder row(String title) => find.widgetWithText(ListTile, title);

Finder inRow(String title, Finder matching) =>
    find.descendant(of: row(title), matching: matching);

/// Lets the UI catch up. Not `pumpAndSettle`: an indeterminate ring animates
/// forever.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Opens the row menu (a long press; rows have no ⋯ or download button).
Future<void> openMenu(WidgetTester tester, String title) async {
  await tester.longPress(row(title));
  await settle(tester);
}

/// Played episodes are not in the default Unplayed tab.
Future<void> showAll(WidgetTester tester) async {
  // The tabs scroll sideways on a narrow screen.
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await settle(tester);
}

/// The ring of a row, if any.
Finder ring(String title) =>
    inRow(title, find.byType(CircularProgressIndicator));

void main() {
  group('not downloaded', () {
    testWidgets('the menu requests the download; the row has no button', (
      tester,
    ) async {
      final manager = await open(tester);
      expect(inRow('E1', find.byTooltip(l10n.episodeDownload)), findsNothing);
      expect(inRow('E2', find.byTooltip(l10n.episodeDownload)), findsNothing);

      await openMenu(tester, 'E1');
      await tester.tap(find.text(l10n.episodeDownload));
      await settle(tester);

      expect(manager.enqueueCalls, hasLength(1));
      expect(manager.enqueueCalls.single.$1.feedUrl, alpha.feedUrl);
      expect(manager.enqueueCalls.single.$2.guid, 'E1');
      // The row follows the manager: queued, with a way to cancel.
      expect(
        inRow('E1', find.byTooltip(l10n.episodeDownloadCancel)),
        findsOneWidget,
      );
      expect(ring('E2'), findsNothing);
    });

    testWidgets('the menu has no delete entry', (tester) async {
      await open(tester);
      await openMenu(tester, 'E1');
      expect(find.text(l10n.episodeMenuAddLast), findsOneWidget);
      expect(find.text(l10n.episodeMenuDeleteDownload), findsNothing);
    });
  });

  group('queued and downloading', () {
    testWidgets('queued: an indeterminate ring that cancels', (tester) async {
      final manager = await open(
        tester,
        downloads: [download('E1', DownloadStatus.queued)],
      );
      final indicator = tester.widget<CircularProgressIndicator>(ring('E1'));
      expect(indicator.value, isNull);
      expect(find.text(l10n.episodeDownloadQueued), findsOneWidget);

      await tester.tap(inRow('E1', find.byTooltip(l10n.episodeDownloadCancel)));
      await settle(tester);
      expect(manager.cancelCalls.single.$2, 'E1');
      expect(ring('E1'), findsNothing);
      // Back to "not downloaded": no control on the row, Download in the menu.
      expect(inRow('E1', find.byTooltip(l10n.episodeDownload)), findsNothing);
      await openMenu(tester, 'E1');
      expect(find.text(l10n.episodeDownload), findsOneWidget);
    });

    testWidgets('downloading: the ring shows the share, and cancels', (
      tester,
    ) async {
      final manager = await open(
        tester,
        downloads: [
          download('E1', DownloadStatus.downloading, bytes: 400, total: 1000),
        ],
      );
      expect(tester.widget<CircularProgressIndicator>(ring('E1')).value, 0.4);
      expect(
        tester.widget<CircularProgressIndicator>(ring('E1')).semanticsLabel,
        l10n.episodeDownloadProgress(40),
      );
      await tester.tap(inRow('E1', find.byTooltip(l10n.episodeDownloadCancel)));
      await settle(tester);
      expect(manager.cancelCalls, hasLength(1));
      expect(manager.all, isEmpty);
    });

    testWidgets('downloading with an unknown size is indeterminate', (
      tester,
    ) async {
      await open(
        tester,
        downloads: [download('E1', DownloadStatus.downloading, bytes: 5)],
      );
      expect(
        tester.widget<CircularProgressIndicator>(ring('E1')).value,
        isNull,
      );
    });

    testWidgets('progress updates move the ring', (tester) async {
      final manager = await open(
        tester,
        downloads: [
          download('E1', DownloadStatus.downloading, bytes: 100, total: 1000),
        ],
      );
      manager.seed(
        download('E1', DownloadStatus.downloading, bytes: 900, total: 1000),
      );
      await settle(tester);
      expect(tester.widget<CircularProgressIndicator>(ring('E1')).value, 0.9);
    });
  });

  group('paused', () {
    testWidgets('shows the indicator and the text; tapping cancels', (
      tester,
    ) async {
      final manager = await open(
        tester,
        downloads: [download('E1', DownloadStatus.paused)],
      );
      expect(
        inRow('E1', find.byIcon(Icons.pause_circle_outline)),
        findsOneWidget,
      );
      expect(find.text(l10n.episodeDownloadPaused), findsOneWidget);
      await tester.tap(
        inRow('E1', find.byTooltip(l10n.episodeDownloadPausedCancel)),
      );
      await settle(tester);
      expect(manager.cancelCalls.single.$2, 'E1');
      expect(
        inRow('E1', find.byIcon(Icons.pause_circle_outline)),
        findsNothing,
      );
    });
  });

  group('downloaded', () {
    testWidgets('shows a check with the size and no download button', (
      tester,
    ) async {
      await open(
        tester,
        downloads: [
          download(
            'E1',
            DownloadStatus.downloaded,
            bytes: 12500000,
            total: 12500000,
          ),
        ],
      );
      expect(inRow('E1', find.byIcon(Icons.download_done)), findsOneWidget);
      expect(
        tester
            .widget<Icon>(inRow('E1', find.byIcon(Icons.download_done)))
            .semanticLabel,
        l10n.episodeDownloadedSize('12.5 MB'),
      );
      expect(inRow('E1', find.byTooltip(l10n.episodeDownload)), findsNothing);
      expect(ring('E1'), findsNothing);
    });

    testWidgets('the menu deletes the download', (tester) async {
      final manager = await open(
        tester,
        downloads: [
          download('E1', DownloadStatus.downloaded, bytes: 10, total: 10),
        ],
      );
      await openMenu(tester, 'E1');
      await tester.tap(find.text(l10n.episodeMenuDeleteDownload));
      await settle(tester);

      expect(manager.deleteCalls.single.$2, 'E1');
      expect(inRow('E1', find.byIcon(Icons.download_done)), findsNothing);
      await openMenu(tester, 'E1');
      expect(find.text(l10n.episodeDownload), findsOneWidget);
    });

    testWidgets('a long press opens the menu with the delete entry', (
      tester,
    ) async {
      await open(
        tester,
        downloads: [
          download('E1', DownloadStatus.downloaded, bytes: 10, total: 10),
        ],
      );
      await tester.longPress(row('E1'));
      await settle(tester);
      expect(find.text(l10n.episodeMenuDeleteDownload), findsOneWidget);
    });
  });

  group('failed', () {
    testWidgets('shows the reason and a retry button', (tester) async {
      final manager = await open(
        tester,
        downloads: [
          download(
            'E1',
            DownloadStatus.failed,
            failure: DownloadFailure.network,
          ),
        ],
      );
      expect(
        find.text(l10n.downloadFailedReason(l10n.downloadFailureNetwork)),
        findsOneWidget,
      );
      await tester.tap(inRow('E1', find.byTooltip(l10n.episodeDownloadRetry)));
      await settle(tester);
      expect(manager.retryCalls.single.$2, 'E1');
      expect(
        inRow('E1', find.byTooltip(l10n.episodeDownloadCancel)),
        findsOneWidget,
      );
      expect(find.textContaining(l10n.downloadFailureNetwork), findsNothing);
    });

    testWidgets('every failure has its own message', (tester) async {
      final reasons = {
        DownloadFailure.network: l10n.downloadFailureNetwork,
        DownloadFailure.server: l10n.downloadFailureServer,
        DownloadFailure.notFound: l10n.downloadFailureNotFound,
        DownloadFailure.storage: l10n.downloadFailureStorage,
        DownloadFailure.incomplete: l10n.downloadFailureIncomplete,
        DownloadFailure.interrupted: l10n.downloadFailureInterrupted,
        DownloadFailure.unknown: l10n.downloadFailureUnknown,
      };
      expect(reasons.values.toSet(), hasLength(7));
      expect(reasons.keys.toSet(), DownloadFailure.values.toSet());
      for (final failure in reasons.keys) {
        await open(
          tester,
          downloads: [download('E1', DownloadStatus.failed, failure: failure)],
        );
        expect(
          find.text(l10n.downloadFailedReason(reasons[failure]!)),
          findsOneWidget,
          reason: '$failure',
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a failure without a reason reads as unknown', (tester) async {
      await open(tester, downloads: [download('E1', DownloadStatus.failed)]);
      expect(
        find.text(l10n.downloadFailedReason(l10n.downloadFailureUnknown)),
        findsOneWidget,
      );
    });
  });

  group('localization', () {
    for (final code in ['es', 'ca']) {
      testWidgets('strings follow the locale ($code)', (tester) async {
        final loc = lookupAppLocalizations(Locale(code));
        await open(
          tester,
          locale: code,
          downloads: [
            download(
              'E1',
              DownloadStatus.failed,
              failure: DownloadFailure.network,
            ),
          ],
        );
        expect(
          find.text(loc.downloadFailedReason(loc.downloadFailureNetwork)),
          findsOneWidget,
        );
        expect(
          inRow('E1', find.byTooltip(loc.episodeDownloadRetry)),
          findsOneWidget,
        );
        await openMenu(tester, 'E2');
        expect(find.text(loc.episodeDownload), findsOneWidget);
        expect(loc.episodeDownload, isNot(l10n.episodeDownload));
        expect(
          loc.episodeMenuDeleteDownload,
          isNot(l10n.episodeMenuDeleteDownload),
        );
      });
    }
  });

  group('layout at 320 points', () {
    void narrow(WidgetTester tester) {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    for (final status in [
      DownloadStatus.queued,
      DownloadStatus.downloading,
      DownloadStatus.paused,
      DownloadStatus.downloaded,
      DownloadStatus.failed,
    ]) {
      testWidgets('a crowded ${status.name} row does not overflow', (
        tester,
      ) async {
        narrow(tester);
        final long = podcastOf(
          'Alpha',
          episodes: [
            Episode(
              guid: 'E1',
              title: 'A very long episode title that has to wrap onto several lines',
              enclosure: Enclosure(url: Uri.parse('https://x.test/e.mp3')),
              publishedAt: DateTime.utc(2024, 3, 15),
              duration: const Duration(hours: 1, minutes: 2, seconds: 3),
              numberDisplay: 'Season 12, episode 345',
            ),
          ],
        );
        final manager = FakeDownloadManager([
          EpisodeDownload(
            feedUrl: long.feedUrl,
            guid: 'E1',
            status: status,
            bytes: 400,
            totalBytes: 1000,
            failure: status == DownloadStatus.failed
                ? DownloadFailure.storage
                : null,
            createdAt: DateTime.utc(2026, 5, 1),
          ),
        ]);
        await pumpApp(
          tester,
          FakePodcastRepository([long]),
          downloads: manager,
          queue: FakeQueueRepository([(long, long.episodes.single)]),
          episodeStates: FakeEpisodeStateRepository({
            (long.feedUrl, 'E1'): const EpisodeState(
              position: Duration(minutes: 10),
            ),
          }),
        );
        await tester.tap(libraryPodcast('Alpha'));
        await settle(tester);

        expect(tester.takeException(), isNull);
        // Queue marker and play control are on screen (a started row is
        // still in the Unplayed tab).
        expect(find.byIcon(Icons.queue_music), findsOneWidget);
        final tile = tester.getRect(find.byType(ListTile));
        expect(tile.right, lessThanOrEqualTo(320));
        final play = tester.getRect(find.byKey(const ValueKey('play-E1')));
        expect(play.right, lessThanOrEqualTo(320));
      });
    }

    testWidgets('a played downloaded row fits too', (tester) async {
      narrow(tester);
      await open(
        tester,
        downloads: [
          download('E1', DownloadStatus.downloaded, bytes: 10, total: 10),
        ],
        states: FakeEpisodeStateRepository({
          (alpha.feedUrl, 'E1'): EpisodeState(
            played: true,
            playedAt: DateTime.utc(2026, 1, 1),
          ),
        }),
      );
      await showAll(tester);
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.download_done), findsOneWidget);
    });
  });
}
