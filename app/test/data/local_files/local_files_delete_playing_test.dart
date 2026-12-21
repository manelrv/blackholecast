import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';

/// Deleting the file that is loaded in the player: playback stops, and the
/// last position the player reports afterwards creates no state row.
void main() {
  late Directory scratch;
  late AppDatabase db;
  late DriftLocalFileLibrary library;
  late DriftEpisodeStateRepository states;
  late FakeEpisodePlayer player;
  late ListeningProgressTracker tracker;
  late LocalFile file;

  Future<int> stateRows() async => (await db.select(db.episodeStates).get())
      .where((r) => r.guid == file.id)
      .length;

  /// Lets the tracker see what the player emitted.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() async {
    scratch = Directory.systemTemp.createTempSync('local_delete_playing');
    db = AppDatabase(NativeDatabase.memory());
    library = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${scratch.path}/my_files'),
    );
    states = DriftEpisodeStateRepository(db);
    final src = File('${scratch.path}/talk.mp3')
      ..writeAsBytesSync([
        for (var i = 0; i < 8; i++) ...[
          0xff,
          0xfb,
          0x90,
          0,
          ...List.filled(413, 0),
        ],
      ]);
    file = await library.import(src.path);
    player = FakeEpisodePlayer();
    tracker = ListeningProgressTracker(player, states);
    await player.play(file.podcast, file.episode);
    player.emit(
      player.state.copyWith(
        playing: true,
        loading: false,
        position: const Duration(minutes: 2),
        duration: const Duration(minutes: 10),
      ),
    );
    await settle();
  });
  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  test('control: while the file exists the position is saved', () async {
    await tracker.flush();
    expect(await stateRows(), 1);
  });

  test(
    'deleting the loaded file unloads it and leaves no state row behind',
    () async {
      await deleteLocalFile(library: library, player: player, id: file.id);
      expect(player.unloadCalls, 1);
      expect(player.state.episode, isNull);
      expect(await library.get(file.id), isNull);
      // The player still reports where it was; the tracker and a natural end
      // write after the delete.
      player.emit(player.state.copyWith(position: const Duration(minutes: 3)));
      await tracker.flush();
      await states.savePosition(
        localFilesFeedUrl,
        file.id,
        const Duration(minutes: 4),
      );
      await states.markPlayed(localFilesFeedUrl, file.id);
      await states.markUnplayed(localFilesFeedUrl, file.id);
      expect(await stateRows(), 0);
    },
  );

  test('deleting another file does not unload what is playing', () async {
    final other = File('${scratch.path}/other.mp3')
      ..writeAsBytesSync(File(file.path).readAsBytesSync());
    final second = await library.import(other.path);
    await deleteLocalFile(library: library, player: player, id: second.id);
    expect(player.unloadCalls, 0);
    expect(player.state.episode, isNotNull);
    expect(await library.get(file.id), isNotNull);
  });
}
