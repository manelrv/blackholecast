import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_network_status.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final alpha = podcastOf('Alpha', episodes: [episodeOf('E1')]);

EpisodeDownload dl(
  DownloadStatus status, {
  bool wifiOnly = true,
  int? total,
  int bytes = 0,
}) => EpisodeDownload(
  feedUrl: alpha.feedUrl,
  guid: 'E1',
  status: status,
  bytes: bytes,
  totalBytes: total,
  wifiOnly: wifiOnly,
  createdAt: DateTime.utc(2026, 5, 1),
);

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

/// Not `pumpAndSettle`: an indeterminate ring animates forever.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

enum Screen { podcast, downloads }

class Opened {
  Opened(this.manager, this.network, this.settings);
  final FakeDownloadManager manager;
  final FakeNetworkStatus network;
  final FakePlaybackSettingsRepository settings;
}

Future<Opened> open(
  WidgetTester tester,
  Screen screen, {
  required EpisodeDownload download,
  NetworkType net = NetworkType.mobile,
  String locale = 'en',
}) async {
  // A previous tree in the same test may still animate a ring.
  await tester.pumpWidget(const SizedBox());
  final manager = FakeDownloadManager([download]);
  final network = FakeNetworkStatus(net);
  final settings = FakePlaybackSettingsRepository();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    downloads: manager,
    network: network,
    settings: settings,
    locale: locale,
  );
  final l10n = l10nOf(locale);
  switch (screen) {
    case Screen.podcast:
      await tester.tap(find.widgetWithText(ListTile, 'Alpha'));
    case Screen.downloads:
      await tester.tap(find.byTooltip(l10n.downloadsTitle));
  }
  await settle(tester);
  return Opened(manager, network, settings);
}

void main() {
  final en = l10nOf('en');
  for (final screen in Screen.values) {
    group('on the ${screen.name} screen', () {
      testWidgets(
        'Wi-Fi only + mobile data: waiting for Wi-Fi, with the action',
        (tester) async {
          for (final status in [DownloadStatus.queued, DownloadStatus.paused]) {
            await open(tester, screen, download: dl(status));
            expect(find.text(en.episodeDownloadWaitingWifi), findsOneWidget);
            expect(find.text(en.episodeDownloadQueued), findsNothing);
            expect(find.text(en.episodeDownloadPaused), findsNothing);
            expect(
              find.widgetWithText(TextButton, en.episodeDownloadUseMobileData),
              findsOneWidget,
            );
            expect(
              find.byTooltip(en.episodeDownloadWaitingWifiCancel),
              findsOneWidget,
            );
          }
        },
      );

      testWidgets('Wi-Fi only + no network: waiting for network, no action', (
        tester,
      ) async {
        await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued),
          net: NetworkType.none,
        );
        expect(find.text(en.episodeDownloadWaitingNetwork), findsOneWidget);
        expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
        expect(find.text(en.episodeDownloadUseMobileData), findsNothing);
        expect(
          find.byTooltip(en.episodeDownloadWaitingNetworkCancel),
          findsOneWidget,
        );
      });

      testWidgets('on Wi-Fi or another network the normal state shows', (
        tester,
      ) async {
        for (final net in [NetworkType.wifi, NetworkType.other]) {
          await open(
            tester,
            screen,
            download: dl(DownloadStatus.queued),
            net: net,
          );
          expect(find.text(en.episodeDownloadQueued), findsOneWidget);
          expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
          expect(find.text(en.episodeDownloadWaitingNetwork), findsNothing);
          expect(find.text(en.episodeDownloadUseMobileData), findsNothing);
          expect(find.byTooltip(en.episodeDownloadCancel), findsOneWidget);
        }
      });

      testWidgets('an attempt that allows mobile data is just queued', (
        tester,
      ) async {
        await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued, wifiOnly: false),
        );
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
        expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
        expect(find.text(en.episodeDownloadUseMobileData), findsNothing);
      });

      testWidgets('without a network a mobile-allowed attempt is still waiting '
          'for network', (tester) async {
        await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued, wifiOnly: false),
          net: NetworkType.none,
        );
        expect(find.text(en.episodeDownloadWaitingNetwork), findsOneWidget);
      });

      testWidgets('a running download never waits', (tester) async {
        await open(
          tester,
          screen,
          download: dl(DownloadStatus.downloading, total: 100, bytes: 10),
        );
        expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
        expect(find.text(en.episodeDownloadUseMobileData), findsNothing);
      });

      testWidgets('follows connectivity changes live', (tester) async {
        final o = await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued),
          net: NetworkType.wifi,
        );
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
        o.network.set(NetworkType.mobile);
        await settle(tester);
        expect(find.text(en.episodeDownloadWaitingWifi), findsOneWidget);
        o.network.set(NetworkType.none);
        await settle(tester);
        expect(find.text(en.episodeDownloadWaitingNetwork), findsOneWidget);
        o.network.set(NetworkType.wifi);
        await settle(tester);
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
      });

      testWidgets('the action re-requests with mobile data for this download '
          'only', (tester) async {
        final o = await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued),
        );
        await tester.tap(find.text(en.episodeDownloadUseMobileData));
        await settle(tester);
        expect(o.manager.downloadOverMobileCalls, [(alpha.feedUrl, 'E1')]);
        expect(o.manager.cancelCalls, isEmpty);
        expect(o.settings.allowMobileDataCalls, isEmpty);
        expect(o.settings.current.allowMobileData, isFalse);
        // The new attempt is queued and no longer waits for Wi-Fi.
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
        expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
        expect(find.text(en.episodeDownloadUseMobileData), findsNothing);
      });

      testWidgets('the control still cancels a waiting download', (
        tester,
      ) async {
        final o = await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued),
        );
        await tester.tap(find.byTooltip(en.episodeDownloadWaitingWifiCancel));
        await settle(tester);
        expect(o.manager.cancelCalls.single.$2, 'E1');
      });

      for (final locale in ['es', 'ca']) {
        testWidgets('$locale strings', (tester) async {
          final l = l10nOf(locale);
          expect(
            l.episodeDownloadWaitingWifi,
            isNot(en.episodeDownloadWaitingWifi),
          );
          expect(
            l.episodeDownloadWaitingNetwork,
            isNot(en.episodeDownloadWaitingNetwork),
          );
          expect(
            l.episodeDownloadUseMobileData,
            isNot(en.episodeDownloadUseMobileData),
          );
          final o = await open(
            tester,
            screen,
            download: dl(DownloadStatus.queued),
            locale: locale,
          );
          expect(find.text(l.episodeDownloadWaitingWifi), findsOneWidget);
          expect(find.text(l.episodeDownloadUseMobileData), findsOneWidget);
          expect(
            find.byTooltip(l.episodeDownloadWaitingWifiCancel),
            findsOneWidget,
          );
          o.network.set(NetworkType.none);
          await settle(tester);
          expect(find.text(l.episodeDownloadWaitingNetwork), findsOneWidget);
          expect(
            find.byTooltip(l.episodeDownloadWaitingNetworkCancel),
            findsOneWidget,
          );
        });
      }

      for (final locale in ['en', 'es', 'ca']) {
        testWidgets('320-pt wide, $locale: no overflow, action reachable', (
          tester,
        ) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await open(
            tester,
            screen,
            download: dl(DownloadStatus.queued),
            locale: locale,
          );
          expect(tester.takeException(), isNull);
          final l = l10nOf(locale);
          final button = find.text(l.episodeDownloadUseMobileData);
          expect(button, findsOneWidget);
          expect(tester.getRect(button).right, lessThanOrEqualTo(320));
          await tester.tap(button);
          await settle(tester);
          expect(tester.takeException(), isNull);
        });
      }
    });
  }
}
