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
  bool auto = false,
}) => EpisodeDownload(
  feedUrl: alpha.feedUrl,
  guid: 'E1',
  status: status,
  bytes: bytes,
  totalBytes: total,
  wifiOnly: wifiOnly,
  auto: auto,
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
  bool settingsDrivenManager = false,
}) async {
  // A previous tree in the same test may still animate a ring.
  await tester.pumpWidget(const SizedBox());
  final settings = FakePlaybackSettingsRepository();
  final manager = FakeDownloadManager([
    download,
  ], settingsDrivenManager ? settings : null);
  final network = FakeNetworkStatus(net);
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    downloads: manager,
    network: network,
    settings: settings,
    locale: locale,
  );
  switch (screen) {
    case Screen.podcast:
      await tester.tap(libraryPodcast('Alpha'));
    case Screen.downloads:
      await openHomeActivity(tester, 'downloads');
  }
  await settle(tester);
  return Opened(manager, network, settings);
}

void main() {
  final en = l10nOf('en');
  for (final screen in Screen.values) {
    group('on the ${screen.name} screen', () {
      for (final status in [DownloadStatus.queued, DownloadStatus.paused]) {
        testWidgets('${status.name}, Wi-Fi only, on mobile data: warns and '
            'offers Open Settings', (tester) async {
          await open(tester, screen, download: dl(status));
          expect(find.text(en.episodeDownloadWaitingWifi), findsOneWidget);
          expect(find.text(en.episodeDownloadMobileDataOff), findsOneWidget);
          expect(
            find.widgetWithText(TextButton, en.episodeDownloadOpenSettings),
            findsOneWidget,
          );
          expect(find.text(en.episodeDownloadQueued), findsNothing);
          expect(find.text(en.episodeDownloadPaused), findsNothing);
          expect(find.text('Download using mobile data'), findsNothing);
          expect(
            find.byTooltip(en.episodeDownloadWaitingWifiCancel),
            findsOneWidget,
          );
        });
      }

      for (final status in [DownloadStatus.queued, DownloadStatus.paused]) {
        testWidgets('${status.name} automatic download on mobile data: says '
            'waiting for Wi-Fi, without the mobile data warning or Open '
            'Settings (it is Wi-Fi only by design)', (tester) async {
          await open(tester, screen, download: dl(status, auto: true));
          expect(find.text(en.episodeDownloadWaitingWifi), findsOneWidget);
          expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
          expect(
            find.widgetWithText(TextButton, en.episodeDownloadOpenSettings),
            findsNothing,
          );
          expect(
            find.byTooltip(en.episodeDownloadWaitingWifiCancel),
            findsOneWidget,
          );
        });
      }

      testWidgets('no network: waiting for network, no warning, no action', (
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
        expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
        expect(find.text(en.episodeDownloadOpenSettings), findsNothing);
        expect(
          find.byTooltip(en.episodeDownloadWaitingNetworkCancel),
          findsOneWidget,
        );
      });

      for (final net in [NetworkType.wifi, NetworkType.other]) {
        testWidgets('on ${net.name} the normal state shows', (tester) async {
          await open(
            tester,
            screen,
            download: dl(DownloadStatus.queued),
            net: net,
          );
          expect(find.text(en.episodeDownloadQueued), findsOneWidget);
          expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
          expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
          expect(find.text(en.episodeDownloadOpenSettings), findsNothing);
          expect(find.byTooltip(en.episodeDownloadCancel), findsOneWidget);
        });
      }

      testWidgets('a queued attempt that allows mobile data is just queued', (
        tester,
      ) async {
        await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued, wifiOnly: false),
        );
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
        expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
        expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
        expect(find.text(en.episodeDownloadUsingMobileData), findsNothing);
      });

      testWidgets('a running Wi-Fi-only download shows no warning', (
        tester,
      ) async {
        await open(
          tester,
          screen,
          download: dl(DownloadStatus.downloading, total: 100, bytes: 10),
        );
        expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
        expect(find.text(en.episodeDownloadWaitingWifi), findsNothing);
        expect(find.text(en.episodeDownloadUsingMobileData), findsNothing);
      });

      testWidgets('running + mobile data allowed + on mobile: reminder', (
        tester,
      ) async {
        await open(
          tester,
          screen,
          download: dl(
            DownloadStatus.downloading,
            wifiOnly: false,
            total: 100,
            bytes: 10,
          ),
        );
        expect(find.text(en.episodeDownloadUsingMobileData), findsOneWidget);
        expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
        expect(find.text(en.episodeDownloadOpenSettings), findsNothing);
        if (screen == Screen.downloads) {
          // The percent stays too.
          expect(find.text(en.episodeDownloadProgress(10)), findsOneWidget);
        }
      });

      for (final net in [
        NetworkType.wifi,
        NetworkType.none,
        NetworkType.other,
      ]) {
        testWidgets('running + mobile allowed on ${net.name}: no reminder', (
          tester,
        ) async {
          await open(
            tester,
            screen,
            download: dl(
              DownloadStatus.downloading,
              wifiOnly: false,
              total: 100,
              bytes: 10,
            ),
            net: net,
          );
          expect(find.text(en.episodeDownloadUsingMobileData), findsNothing);
        });
      }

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
        expect(find.text(en.episodeDownloadMobileDataOff), findsOneWidget);
        o.network.set(NetworkType.none);
        await settle(tester);
        expect(find.text(en.episodeDownloadWaitingNetwork), findsOneWidget);
        expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
        o.network.set(NetworkType.wifi);
        await settle(tester);
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
      });

      testWidgets('the reminder follows connectivity changes live', (
        tester,
      ) async {
        final o = await open(
          tester,
          screen,
          download: dl(
            DownloadStatus.downloading,
            wifiOnly: false,
            total: 100,
            bytes: 10,
          ),
          net: NetworkType.wifi,
        );
        expect(find.text(en.episodeDownloadUsingMobileData), findsNothing);
        o.network.set(NetworkType.mobile);
        await settle(tester);
        expect(find.text(en.episodeDownloadUsingMobileData), findsOneWidget);
        o.network.set(NetworkType.wifi);
        await settle(tester);
        expect(find.text(en.episodeDownloadUsingMobileData), findsNothing);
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

      testWidgets('Open Settings shows Settings at the Downloads section, '
          'turning the switch on replaces the attempt and clears the warning', (
        tester,
      ) async {
        final o = await open(
          tester,
          screen,
          download: dl(DownloadStatus.queued),
          settingsDrivenManager: true,
        );
        await tester.tap(find.text(en.episodeDownloadOpenSettings));
        await settle(tester);
        // The Downloads and storage section is on top of the Settings list,
        // its Downloads group on screen, not scrolled away.
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('settings-section-title')),
              )
              .data,
          en.settingsSectionDownloads,
        );
        expect(find.byKey(const ValueKey('settings-title')), findsNothing);
        final section = find.text(en.settingsDownloads);
        expect(section, findsOneWidget);
        final view = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(tester.getRect(section).top, greaterThanOrEqualTo(0));
        expect(tester.getRect(section).bottom, lessThanOrEqualTo(view.height));
        final toggle = find.widgetWithText(
          SwitchListTile,
          en.settingsAllowMobileData,
        );
        expect(tester.getRect(toggle).bottom, lessThanOrEqualTo(view.height));
        expect(o.manager.downloadOverMobileCalls, isEmpty);

        await tester.tap(toggle);
        await settle(tester);
        expect(o.settings.current.allowMobileData, isTrue);
        expect(o.manager.downloadOverMobileCalls, [(alpha.feedUrl, 'E1')]);
        expect((await o.manager.get(alpha.feedUrl, 'E1'))!.wifiOnly, isFalse);

        // Back leaves the section for the Settings list, then Settings.
        await tester.pageBack();
        await settle(tester);
        expect(find.byKey(const ValueKey('settings-title')), findsOneWidget);
        await tester.pageBack();
        await settle(tester);
        expect(find.text(en.episodeDownloadMobileDataOff), findsNothing);
        expect(find.text(en.episodeDownloadOpenSettings), findsNothing);
        expect(find.text(en.episodeDownloadQueued), findsOneWidget);
      });

      for (final locale in ['es', 'ca']) {
        testWidgets('$locale strings', (tester) async {
          final l = l10nOf(locale);
          for (final key in [
            (l.episodeDownloadWaitingWifi, en.episodeDownloadWaitingWifi),
            (l.episodeDownloadWaitingNetwork, en.episodeDownloadWaitingNetwork),
            (l.episodeDownloadMobileDataOff, en.episodeDownloadMobileDataOff),
            (l.episodeDownloadOpenSettings, en.episodeDownloadOpenSettings),
            (
              l.episodeDownloadUsingMobileData,
              en.episodeDownloadUsingMobileData,
            ),
          ]) {
            expect(key.$1, isNot(key.$2));
          }
          final o = await open(
            tester,
            screen,
            download: dl(DownloadStatus.queued),
            locale: locale,
          );
          expect(find.text(l.episodeDownloadWaitingWifi), findsOneWidget);
          expect(find.text(l.episodeDownloadMobileDataOff), findsOneWidget);
          expect(find.text(l.episodeDownloadOpenSettings), findsOneWidget);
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
          // The reminder of a running mobile-allowed download.
          o.manager.seed(
            dl(
              DownloadStatus.downloading,
              wifiOnly: false,
              total: 100,
              bytes: 10,
            ),
          );
          o.network.set(NetworkType.mobile);
          await settle(tester);
          expect(find.text(l.episodeDownloadUsingMobileData), findsOneWidget);
        });
      }

      for (final locale in ['en', 'es', 'ca']) {
        testWidgets('320-pt wide, $locale: no overflow, action reachable, '
            'Settings at Downloads', (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final l = l10nOf(locale);
          final o = await open(
            tester,
            screen,
            download: dl(DownloadStatus.queued),
            locale: locale,
          );
          expect(tester.takeException(), isNull);
          for (final text in [
            l.episodeDownloadWaitingWifi,
            l.episodeDownloadMobileDataOff,
            l.episodeDownloadOpenSettings,
          ]) {
            final f = find.text(text);
            expect(f, findsOneWidget);
            expect(tester.getRect(f).right, lessThanOrEqualTo(320));
          }
          // The reminder fits too.
          o.manager.seed(
            dl(
              DownloadStatus.downloading,
              wifiOnly: false,
              total: 100,
              bytes: 10,
            ),
          );
          await settle(tester);
          expect(find.text(l.episodeDownloadUsingMobileData), findsOneWidget);
          expect(tester.takeException(), isNull);
          o.manager.seed(dl(DownloadStatus.queued));
          await settle(tester);

          // The taller header can push the row below the fold.
          await tester.ensureVisible(find.text(l.episodeDownloadOpenSettings));
          await tester.pump();
          await tester.tap(find.text(l.episodeDownloadOpenSettings));
          await settle(tester);
          expect(tester.takeException(), isNull);
          final section = find.text(l.settingsDownloads);
          expect(tester.getRect(section).top, greaterThanOrEqualTo(0));
          expect(tester.getRect(section).bottom, lessThanOrEqualTo(640));
          final toggle = find.widgetWithText(
            SwitchListTile,
            l.settingsAllowMobileData,
          );
          expect(tester.getRect(toggle).bottom, lessThanOrEqualTo(640));
        });
      }
    });
  }
}
