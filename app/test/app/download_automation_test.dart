import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_auto_downloader.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

void main() {
  testWidgets('runs the auto-downloader when the app starts, even when the '
      'feed refresh is skipped as not stale', (tester) async {
    final auto = FakeAutoDownloader();
    await pumpApp(tester, FakePodcastRepository(), autoDownloader: auto);
    // Once on start, once after the refresh that followed.
    expect(auto.runCalls, greaterThanOrEqualTo(1));
  });

  testWidgets('runs it again when the app resumes, within the 15 minutes the '
      'feeds are not refreshed again', (tester) async {
    final auto = FakeAutoDownloader();
    final repo = FakePodcastRepository();
    await pumpApp(tester, repo, autoDownloader: auto);
    final before = auto.runCalls;
    final refreshes = repo.refreshAllCalls;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(repo.refreshAllCalls, refreshes, reason: 'not stale');
    expect(auto.runCalls, before + 1);
  });

  testWidgets('a failing auto-downloader never breaks the app', (tester) async {
    final auto = FakeAutoDownloader()..failure = StateError('boom');
    await pumpApp(tester, FakePodcastRepository(), autoDownloader: auto);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delete-after-listening is active while the app runs', (
    tester,
  ) async {
    final podcast = podcastOf('P');
    final states = FakeEpisodeStateRepository();
    final downloads = FakeDownloadManager([
      EpisodeDownload(
        feedUrl: podcast.feedUrl,
        guid: 'heard',
        status: DownloadStatus.downloaded,
        createdAt: DateTime.utc(2026, 5, 1),
      ),
    ]);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      episodeStates: states,
      downloads: downloads,
      player: FakeEpisodePlayer(),
    );
    await states.markPlayed(podcast.feedUrl, 'heard');
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
    }
    expect(await downloads.get(podcast.feedUrl, 'heard'), isNull);
  });

  testWidgets('the foreground flag follows the lifecycle: paused and hidden '
      'are background, inactive and resumed are foreground', (tester) async {
    await pumpApp(tester, FakePodcastRepository());
    final container = ProviderScope.containerOf(
      tester.element(find.byType(BlackholeCastApp)),
    );
    bool foreground() => container.read(appForegroundProvider).value;
    expect(foreground(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(foreground(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(foreground(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(foreground(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(foreground(), isTrue);
  });
}
