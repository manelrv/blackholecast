import 'dart:async';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/downloads/download_stall.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/pump_app.dart' show libraryPodcast;
import 'waiting_for_wifi_test.dart'
    show Opened, Screen, dl, l10nOf, open, settle;

/// Rule B of I28: a running download with no bytes for [downloadStallTimeout],
/// with the app open and a network, says the server does not respond; it is
/// never cancelled or failed by that.
void main() {
  final en = l10nOf('en');
  final stalled = en.episodeDownloadStalled;

  // A test binding starts with an unknown lifecycle, which counts as not open
  // (see the cold start test); these tests run with the app open.
  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );

  test('the timeout is 60 seconds', () {
    expect(downloadStallTimeout, const Duration(seconds: 60));
  });

  test('the message is translated (en, es, ca)', () {
    expect(stalled, "The server isn't responding. Still trying.");
    expect(
      lookupAppLocalizations(const Locale('es')).episodeDownloadStalled,
      'El servidor no responde. Se sigue intentando.',
    );
    expect(
      lookupAppLocalizations(const Locale('ca')).episodeDownloadStalled,
      'El servidor no respon. Es continua intentant.',
    );
  });

  for (final screen in Screen.values) {
    group('on the ${screen.name} screen', () {
      Future<Opened> openWith(
        WidgetTester tester,
        EpisodeDownload download, {
        NetworkType net = NetworkType.wifi,
      }) => open(tester, screen, download: download, net: net);

      for (final status in [
        DownloadStatus.downloading,
        DownloadStatus.queued,
      ]) {
        testWidgets('B1: ${status.name} at 0 bytes for 60 s says so and keeps '
            'trying', (tester) async {
          final o = await openWith(tester, dl(status, wifiOnly: false));
          await tester.pump(const Duration(seconds: 55));
          expect(find.text(stalled), findsNothing);
          await tester.pump(const Duration(seconds: 5));
          await settle(tester);
          expect(find.text(stalled), findsOneWidget);
          expect(o.manager.cancelCalls, isEmpty);
          expect(o.manager.retryCalls, isEmpty);
          expect(find.text(en.episodeDownloadQueued), findsNothing);
        });
      }

      testWidgets('B2: bytes arriving take the text away', (tester) async {
        final o = await openWith(
          tester,
          dl(DownloadStatus.downloading, wifiOnly: false),
        );
        await tester.pump(const Duration(seconds: 61));
        await settle(tester);
        expect(find.text(stalled), findsOneWidget);

        o.manager.seed(
          dl(
            DownloadStatus.downloading,
            wifiOnly: false,
            bytes: 1000,
            total: 1000000,
          ),
        );
        await settle(tester);
        expect(find.text(stalled), findsNothing);
        // And the count starts again from zero if it stalls once more.
        o.manager.seed(dl(DownloadStatus.downloading, wifiOnly: false));
        await tester.pump(const Duration(seconds: 30));
        expect(find.text(stalled), findsNothing);
      });

      testWidgets('B2: a failed download shows its reason, not the text', (
        tester,
      ) async {
        final o = await openWith(
          tester,
          dl(DownloadStatus.downloading, wifiOnly: false),
        );
        await tester.pump(const Duration(seconds: 61));
        await settle(tester);
        o.manager.seed(
          EpisodeDownload(
            feedUrl: dl(DownloadStatus.failed).feedUrl,
            guid: 'E1',
            status: DownloadStatus.failed,
            failure: DownloadFailure.server,
            createdAt: DateTime.utc(2026, 5, 1),
          ),
        );
        await settle(tester);
        expect(find.text(stalled), findsNothing);
        expect(
          find.text(en.downloadFailedReason(en.downloadFailureServer)),
          findsOneWidget,
        );
      });

      testWidgets('B3: waiting for the network keeps its own text', (
        tester,
      ) async {
        await openWith(
          tester,
          dl(DownloadStatus.queued, wifiOnly: false),
          net: NetworkType.none,
        );
        await tester.pump(const Duration(minutes: 3));
        await settle(tester);
        expect(find.text(stalled), findsNothing);
        expect(find.text(en.episodeDownloadWaitingNetwork), findsOneWidget);
      });

      testWidgets('B3: waiting for Wi-Fi keeps its own text', (tester) async {
        await openWith(
          tester,
          dl(DownloadStatus.queued),
          net: NetworkType.mobile,
        );
        await tester.pump(const Duration(minutes: 3));
        await settle(tester);
        expect(find.text(stalled), findsNothing);
        expect(find.text(en.episodeDownloadWaitingWifi), findsOneWidget);
      });

      testWidgets('B3: paused keeps its own text', (tester) async {
        await openWith(tester, dl(DownloadStatus.paused, wifiOnly: false));
        await tester.pump(const Duration(minutes: 3));
        await settle(tester);
        expect(find.text(stalled), findsNothing);
        expect(find.text(en.episodeDownloadPaused), findsOneWidget);
      });

      testWidgets('B4: in the background it never shows; back in the '
          'foreground the count starts again', (tester) async {
        await openWith(tester, dl(DownloadStatus.downloading, wifiOnly: false));
        await tester.pump(const Duration(seconds: 30));
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump(const Duration(minutes: 3));
        expect(find.text(stalled), findsNothing);

        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump(const Duration(seconds: 59));
        expect(find.text(stalled), findsNothing);
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
        expect(find.text(stalled), findsOneWidget);
      });

      testWidgets('existing texts do not change: a download that moves shows '
          'its progress and no stall', (tester) async {
        await openWith(
          tester,
          dl(
            DownloadStatus.downloading,
            wifiOnly: false,
            bytes: 300000,
            total: 1000000,
          ),
        );
        await tester.pump(const Duration(minutes: 3));
        await settle(tester);
        expect(find.text(stalled), findsNothing);
        if (screen == Screen.downloads) {
          expect(find.text(en.episodeDownloadProgress(30)), findsOneWidget);
        }
      });
    });
  }

  testWidgets('B5: leaving the screen and coming back does not restart the '
      'count', (tester) async {
    await open(
      tester,
      Screen.podcast,
      download: dl(DownloadStatus.downloading, wifiOnly: false),
      net: NetworkType.wifi,
    );
    await tester.pump(const Duration(seconds: 40));
    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(seconds: 10));
    await tester.tap(libraryPodcast('Alpha'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(stalled), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(find.text(stalled), findsOneWidget);
  });

  group('the tracker', () {
    EpisodeDownload download(
      String guid,
      DownloadStatus status, {
      int bytes = 0,
    }) => EpisodeDownload(
      feedUrl: Uri.parse('https://example.com/feed'),
      guid: guid,
      status: status,
      bytes: bytes,
      createdAt: DateTime.utc(2026, 5, 1),
    );

    ProviderContainer containerOf(
      WidgetTester tester,
      List<EpisodeDownload> initial,
      StreamController<List<EpisodeDownload>> ctl,
    ) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer(
        overrides: [
          downloadsProvider.overrideWith((ref) => ctl.stream),
          networkTypeProvider.overrideWith(
            (ref) => Stream.value(NetworkType.wifi),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    testWidgets('a finished or cancelled download leaves no entry or timer', (
      tester,
    ) async {
      final ctl = StreamController<List<EpisodeDownload>>();
      addTearDown(ctl.close);
      final container = containerOf(tester, [], ctl);
      container.listen(downloadStallProvider, (_, _) {});
      ctl.add([
        download('a', DownloadStatus.downloading),
        download('b', DownloadStatus.queued),
        download('c', DownloadStatus.downloading),
      ]);
      await tester.pump(const Duration(seconds: 30));
      // a finishes, b is cancelled (gone), c receives bytes.
      ctl.add([
        download('a', DownloadStatus.downloaded, bytes: 10),
        download('c', DownloadStatus.downloading, bytes: 5),
      ]);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(minutes: 5));
      expect(container.read(downloadStallProvider), isEmpty);
    });

    testWidgets('1000 downloads leave no timer behind', (tester) async {
      final ctl = StreamController<List<EpisodeDownload>>();
      addTearDown(ctl.close);
      final container = containerOf(tester, [], ctl);
      container.listen(downloadStallProvider, (_, _) {});
      ctl.add([
        for (var i = 0; i < 1000; i++)
          download('g$i', DownloadStatus.downloading),
      ]);
      await tester.pump(const Duration(seconds: 1));
      ctl.add([
        for (var i = 0; i < 1000; i++)
          download('g$i', DownloadStatus.downloaded, bytes: 1),
      ]);
      await tester.pump(const Duration(seconds: 1));
      // Pending timers would fail the test at its end; stalled would be set
      // if any had survived the 60 s.
      await tester.pump(const Duration(minutes: 2));
      expect(container.read(downloadStallProvider), isEmpty);
    });

    testWidgets('1000 stalled downloads are all released at dispose', (
      tester,
    ) async {
      final ctl = StreamController<List<EpisodeDownload>>();
      addTearDown(ctl.close);
      final container = containerOf(tester, [], ctl);
      container.listen(downloadStallProvider, (_, _) {});
      ctl.add([
        for (var i = 0; i < 1000; i++)
          download('g$i', DownloadStatus.downloading),
      ]);
      await tester.pump(const Duration(seconds: 1));
      container.dispose();
    });
  });
}
