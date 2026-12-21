import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/ax_tree_audit.dart';
import '../../support/fake_desktop_window.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// The desktop shell must send the AX bridge a tree it accepts: Flutter
/// 3.50.0's bridge rejects an update with a node that no children list
/// reaches ("0 will not be in the tree and is not the new root") and then
/// every update after it (flutter/flutter#193588). In the real macOS app the
/// first update was rejected: the modal barrier of the destinations' routes
/// blocked the semantics of the sidebar and the title bar, so the search
/// field's OverlayPortal anchor left the tree while its overlay child was
/// still sent. See [auditAxTree].
const _withBar = PlatformServices(
  nativeAudioEngine: false,
  androidEffects: false,
  backgroundRefresh: false,
  quickActions: false,
  appIntents: false,
  windowControls: false,
  homeWidget: false,
  desktopWindow: true,
  menuBar: false,
  unifiedTitleBar: true,
  onDeviceTranscription: false,
);

final _l10n = lookupAppLocalizations(const Locale('en'));
final _alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

void main() {
  late AxTreeWatcher watcher;
  late FakeEpisodePlayer player;
  late FakeDownloadManager downloads;

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1512, 948);
    addTearDown(tester.view.reset);
    watcher = AxTreeWatcher.start(tester);
    player = FakeEpisodePlayer();
    downloads = FakeDownloadManager([
      EpisodeDownload(
        feedUrl: _alpha.feedUrl,
        guid: _alpha.episodes.single.guid,
        status: DownloadStatus.downloaded,
        bytes: 10,
        totalBytes: 10,
        createdAt: DateTime.utc(2026, 5, 1),
      ),
    ]);
    await pumpApp(
      tester,
      FakePodcastRepository([_alpha]),
      player: player,
      downloads: downloads,
      overrides: [
        platformServicesProvider.overrideWithValue(_withBar),
        desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
      ],
    );
    await tester.pumpAndSettle();
  }

  testWidgets('launch: the sidebar and the title bar are in the tree', (
    tester,
  ) async {
    await open(tester);
    // getSemantics falls back to an ancestor when the node is missing.
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('sidebar-nav-library')))
          .label,
      isNotEmpty,
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('top-bar-search'))).label,
      isNotEmpty,
    );
    watcher.expectValid();
  });

  testWidgets('a podcast page and the search panel', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(ValueKey('sidebar-podcast-${_alpha.feedUrl}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('top-bar-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('top-bar-search')), 'a');
    await tester.pumpAndSettle();
    watcher.expectValid();
  });

  testWidgets('delete the download of the episode that is playing', (
    tester,
  ) async {
    await open(tester);
    final episode = _alpha.episodes.single;
    player.emit(
      PlaybackState(
        podcast: _alpha,
        episode: episode,
        duration: const Duration(minutes: 4),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('sidebar-podcast-${_alpha.feedUrl}')));
    await tester.pumpAndSettle();
    await tester.longPress(find.widgetWithText(ListTile, 'Pilot'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_l10n.episodeMenuDeleteDownload));
    await tester.pumpAndSettle();
    expect(downloads.deleteCalls.single.$2, episode.guid);
    watcher.expectValid();
  });
}
