import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';
import '../support/semantics_reparent_recorder.dart';
import 'downloads_screen_test.dart' show alpha, dl, l10n, row, settle;

/// Deleting the download of the episode that is playing must not move a
/// semantics node to another parent (see SemanticsReparentRecorder).
void main() {
  for (final (name, size) in [
    ('phone', const Size(599, 1300)),
    ('desktop', const Size(1300, 900)),
  ]) {
    testWidgets('delete the download of the loaded episode, $name', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final recorder = SemanticsReparentRecorder.start(tester);
      final manager = FakeDownloadManager([
        dl(
          alpha,
          'A1',
          DownloadStatus.downloaded,
          bytes: 1000000,
          total: 1000000,
        ),
        dl(
          alpha,
          'A2',
          DownloadStatus.downloaded,
          bytes: 1000000,
          total: 1000000,
        ),
      ]);
      final player = FakeEpisodePlayer();
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        downloads: manager,
        player: player,
      );
      player.emit(
        PlaybackState(
          podcast: alpha,
          episode: alpha.episodes.first,
          playing: true,
          duration: const Duration(minutes: 30),
        ),
      );
      await tester.pumpAndSettle();
      await openHomeActivity(tester, 'downloads');
      recorder.reset();
      await tester.tap(
        find.descendant(
          of: row('A1'),
          matching: find.byTooltip(l10n.episodeOptions),
        ),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.episodeMenuDeleteDownload));
      await settle(tester);
      expect(manager.deleteCalls.single.$2, 'A1');
      recorder.expectNone();
    });
  }
}
