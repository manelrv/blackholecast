import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/downloads/download_stall.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'waiting_for_wifi_test.dart'
    show Opened, Screen, dl, l10nOf, open, settle;

/// Rule B of I28: a running download with no bytes for [downloadStallTimeout],
/// with the app open and a network, says the server does not respond; it is
/// never cancelled or failed by that.
void main() {
  final en = l10nOf('en');
  final stalled = en.episodeDownloadStalled;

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
}
