import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/local_file_samples.dart';
import '../support/pump_app.dart';

/// The automatic deletion of My files runs when the app starts and resumes
/// (I42, S9).
void main() {
  final now = DateTime.utc(2026, 12, 19, 12);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
    }
  }

  FakeEpisodeStateRepository finished(String id) => FakeEpisodeStateRepository()
    ..seed(localFilesFeedUrl, id, EpisodeState(played: true, playedAt: now));

  const whenFinished = AutoDeleteSettings(played: PlayedFilesRule.whenFinished);

  testWidgets('when the app starts a finished file goes, a new one stays', (
    tester,
  ) async {
    final library = FakeLocalFileLibrary([
      localFileOf('done'),
      localFileOf('new', minute: 1),
    ]);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      episodeStates: finished('done'),
      autoDeleteStore: MemoryAutoDeleteStore(settings: whenFinished),
      autoDeleteClock: () => now,
    );
    await settle(tester);
    expect(library.deleted, ['done']);
  });

  testWidgets('with both settings Never nothing is deleted at start', (
    tester,
  ) async {
    final library = FakeLocalFileLibrary([localFileOf('done')]);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      episodeStates: finished('done'),
      autoDeleteClock: () => now,
    );
    await settle(tester);
    expect(library.deleted, isEmpty);
  });

  testWidgets('when the app resumes it runs again', (tester) async {
    final library = FakeLocalFileLibrary();
    final states = finished('done');
    final store = MemoryAutoDeleteStore(settings: whenFinished);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      episodeStates: states,
      autoDeleteStore: store,
      autoDeleteClock: () => now,
    );
    await settle(tester);
    expect(library.deleted, isEmpty);

    library.add(localFileOf('done'));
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
    await settle(tester);
    expect(library.deleted, ['done']);
  });

  testWidgets('the file loaded in the player is not deleted at start', (
    tester,
  ) async {
    final file = localFileOf('done');
    final library = FakeLocalFileLibrary([file]);
    final player = FakeEpisodePlayer();
    await player.play(file.podcast, file.episode);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      episodeStates: finished('done'),
      player: player,
      autoDeleteStore: MemoryAutoDeleteStore(settings: whenFinished),
      autoDeleteClock: () => now,
    );
    await settle(tester);
    expect(library.deleted, isEmpty);
    expect(player.unloadCalls, 0);
  });
}
