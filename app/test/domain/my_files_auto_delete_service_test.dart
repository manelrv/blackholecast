import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/local_files/auto_delete_store.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:blackholecast/domain/my_files_auto_delete_service.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_local_files.dart';

/// Marks one read of a file's state with a change of mind: the listener marks
/// it unplayed after the pass looked at the list.
class _ChangesItsMind extends FakeEpisodeStateRepository {
  String? flipId;

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async {
    if (guid == flipId) {
      flipId = null;
      await markUnplayed(feedUrl, guid);
    }
    return super.get(feedUrl, guid);
  }
}

void main() {
  const day = Duration(days: 1);
  var now = DateTime.utc(2026, 12, 19, 12);
  late FakeLocalFileLibrary library;
  late _ChangesItsMind states;
  late FakeEpisodePlayer player;
  late MemoryAutoDeleteStore store;
  late MyFilesAutoDelete service;

  LocalFile file(String id, {required DateTime addedAt}) => LocalFile(
    id: id,
    title: id,
    path: '/files/$id.mp3',
    originalName: '$id.mp3',
    sizeBytes: 10,
    mimeType: 'audio/mpeg',
    addedAt: addedAt,
  );

  void seedPlayed(String id, DateTime at) => states.seed(
    localFilesFeedUrl,
    id,
    EpisodeState(played: true, playedAt: at),
  );

  void build({
    AutoDeleteSettings settings = const AutoDeleteSettings(),
    AutoDeleteMarks marks = const AutoDeleteMarks(),
  }) {
    store = MemoryAutoDeleteStore(settings: settings, marks: marks);
    service = MyFilesAutoDelete(
      library: library,
      states: states,
      store: store,
      player: player,
      clock: () => now,
    );
  }

  setUp(() {
    now = DateTime.utc(2026, 12, 19, 12);
    library = FakeLocalFileLibrary();
    states = _ChangesItsMind();
    player = FakeEpisodePlayer();
  });

  tearDown(() => service.dispose());

  group('both settings Never', () {
    test('a pass deletes nothing and writes nothing', () async {
      library
        ..add(file('old', addedAt: now.subtract(day * 500)))
        ..add(file('done', addedAt: now.subtract(day * 500)));
      seedPlayed('done', now.subtract(day * 400));
      build();
      await service.run();
      await service.updateWarnings();
      expect(library.deleted, isEmpty);
      expect(library.deleted, isEmpty);
      expect(store.markWrites, 0);
    });

    test('a played event deletes nothing either', () async {
      library.add(file('done', addedAt: now.subtract(day * 5)));
      build();
      seedPlayed('done', now);
      await states.markUnplayed(localFilesFeedUrl, 'done');
      await states.markPlayed(localFilesFeedUrl, 'done');
      await pumpEventQueue();
      expect(library.deleted, isEmpty);
    });
  });

  group('played files', () {
    test('when finished: the played file goes through the delete path, '
        'the unplayed and the one in progress stay', () async {
      library
        ..add(file('done', addedAt: now.subtract(day * 5)))
        ..add(file('new', addedAt: now.subtract(day * 5)))
        ..add(file('half', addedAt: now.subtract(day * 5)));
      seedPlayed('done', now);
      states.seed(
        localFilesFeedUrl,
        'half',
        const EpisodeState(position: Duration(minutes: 4)),
      );
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await service.run();
      expect(library.deleted, ['done']);
      expect(library.deleted, ['done']);
    });

    test('a file that finishes is deleted as it finishes', () async {
      library.add(file('f', addedAt: now.subtract(day * 5)));
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await states.markPlayed(localFilesFeedUrl, 'f');
      await pumpEventQueue();
      expect(library.deleted, ['f']);
    });

    test('an episode that finishes is not looked at', () async {
      library.add(file('f', addedAt: now.subtract(day * 5)));
      seedPlayed('f', now);
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await states.markPlayed(Uri.parse('https://example.com/feed'), 'ep');
      await pumpEventQueue();
      expect(library.deleted, isEmpty);
    });

    test('7 days: not yet at 7 days minus a second, yes at 7 days', () async {
      library.add(file('f', addedAt: now.subtract(day * 50)));
      seedPlayed('f', now.subtract(day * 7).add(const Duration(seconds: 1)));
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.afterSevenDays,
        ),
      );
      await service.run();
      expect(library.deleted, isEmpty);
      now = now.add(const Duration(seconds: 1));
      await service.run();
      expect(library.deleted, ['f']);
    });

    test('a pass is idempotent: the second one deletes nothing more', () async {
      library.add(file('f', addedAt: now.subtract(day * 5)));
      seedPlayed('f', now);
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await service.run();
      await service.run();
      await Future.wait([service.run(), service.run()]);
      expect(library.deleted, ['f']);
    });

    test('a file marked unplayed while the pass runs is not deleted', () async {
      library.add(file('f', addedAt: now.subtract(day * 5)));
      seedPlayed('f', now);
      states.flipId = 'f';
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await service.run();
      expect(library.deleted, isEmpty);
      expect(library.deleted, isEmpty);
    });

    test('a copy that cannot be removed leaves its row and mark, does not '
        'stop the others, does not throw, and is retried', () async {
      library
        ..add(file('a', addedAt: now.subtract(day * 5)))
        ..add(file('b', addedAt: now.subtract(day * 5)));
      seedPlayed('a', now);
      seedPlayed('b', now);
      library.failDelete.add('a');
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await service.run();
      expect(library.deleted, ['b']);
      expect(await library.get('a'), isNotNull);
      library.failDelete.clear();
      await service.run();
      expect(library.deleted, ['b', 'a']);
    });

    test(
      'no deleting pass while an import runs; the next one deletes',
      () async {
        library.add(file('f', addedAt: now.subtract(day * 5)));
        seedPlayed('f', now);
        build(
          settings: const AutoDeleteSettings(
            played: PlayedFilesRule.whenFinished,
          ),
        );
        library.importing = true;
        await service.run();
        expect(library.deleted, isEmpty);
        library.importing = false;
        await service.run();
        expect(library.deleted, ['f']);
      },
    );
  });

  group('the file in the player', () {
    Future<void> load(LocalFile f) => player.play(f.podcast, f.episode);

    test('is skipped while it is loaded, and goes once something else is '
        'loaded or it is unloaded', () async {
      final f = file('f', addedAt: now.subtract(day * 5));
      library.add(f);
      seedPlayed('f', now);
      await load(f);
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await service.run();
      expect(library.deleted, isEmpty);
      expect(player.unloadCalls, 0);

      await player.unload();
      await pumpEventQueue();
      expect(library.deleted, ['f']);
    });

    test('an episode of a podcast with the same id is not the file', () async {
      library.add(file('f', addedAt: now.subtract(day * 5)));
      seedPlayed('f', now);
      final other = Podcast(
        feedUrl: Uri.parse('https://example.com/feed'),
        title: 'P',
      );
      await player.play(
        other,
        Episode(
          guid: 'f',
          title: 'E',
          enclosure: Enclosure(
            url: Uri.parse('https://example.com/e.mp3'),
            mimeType: 'audio/mpeg',
          ),
          publishedAt: now,
          firstSeenAt: now,
        ),
      );
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
      );
      await service.run();
      expect(library.deleted, ['f']);
    });
  });

  group('unplayed files', () {
    const s30 = AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays);

    test('an old file is only marked on the first pass, never deleted, '
        'and goes 7 days after that mark on the clock', () async {
      library.add(file('old', addedAt: now.subtract(day * 200)));
      build(settings: s30);
      await service.run();
      expect(library.deleted, isEmpty);
      expect((await store.readMarks()).warned, {'old': now});

      now = now.add(day * 7).subtract(const Duration(milliseconds: 1));
      await service.run();
      expect(library.deleted, isEmpty);

      now = now.add(const Duration(milliseconds: 1));
      await service.run();
      expect(library.deleted, ['old']);
      expect((await store.readMarks()).warned, isEmpty);
    });

    test('the mark keeps its first time over later passes', () async {
      library.add(file('old', addedAt: now.subtract(day * 200)));
      build(settings: s30);
      await service.run();
      final first = now;
      now = now.add(day * 3);
      await service.run();
      expect((await store.readMarks()).warned['old'], first);
    });

    test('updateWarnings marks the listed files and deletes nothing, even '
        'a finished file under "when finished"', () async {
      library
        ..add(file('old', addedAt: now.subtract(day * 200)))
        ..add(file('done', addedAt: now.subtract(day * 200)));
      seedPlayed('done', now.subtract(day * 100));
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
      );
      await service.updateWarnings();
      expect(library.deleted, isEmpty);
      expect((await store.readMarks()).warned.keys, ['old']);
    });

    test('Keep exempts the file and removes its mark', () async {
      library.add(file('old', addedAt: now.subtract(day * 200)));
      build(settings: s30);
      await service.run();
      await service.keep('old');
      expect((await store.readMarks()).kept, {'old'});
      expect((await store.readMarks()).warned, isEmpty);
      now = now.add(day * 60);
      await service.run();
      expect(library.deleted, isEmpty);
      expect((await store.readMarks()).warned, isEmpty);
    });

    test('a file removed by hand loses its marks and its keep', () async {
      library.add(file('old', addedAt: now.subtract(day * 200)));
      build(settings: s30);
      await service.run();
      await service.keep('old');
      await library.delete('old');
      await service.run();
      expect((await store.readMarks()).kept, isEmpty);
    });
  });

  group('settings', () {
    test(
      'turning Never on again after it was on restarts the window',
      () async {
        library.add(file('old', addedAt: now.subtract(day * 200)));
        build(
          settings: const AutoDeleteSettings(
            unplayed: UnplayedFilesRule.afterThirtyDays,
          ),
        );
        await service.run();
        await store.writeSettings(const AutoDeleteSettings());
        now = now.add(day * 20);
        await service.run();
        expect((await store.readMarks()).warned, isEmpty);
        await store.writeSettings(
          const AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays),
        );
        await service.run();
        expect(library.deleted, isEmpty);
        expect((await store.readMarks()).warned, {'old': now});
      },
    );
  });

  group('with the real library', () {
    late Directory scratch;
    late AppDatabase db;

    setUp(() {
      scratch = Directory.systemTemp.createTempSync('auto_delete_real');
      db = AppDatabase(NativeDatabase.memory());
    });
    tearDown(() async {
      await db.close();
      scratch.deleteSync(recursive: true);
    });

    test('the file, its state and its copy go through '
        'LocalFileLibrary.delete; a kept and an unplayed file stay', () async {
      final real = DriftLocalFileLibrary(
        db,
        directory: () async => Directory('${scratch.path}/my_files'),
      );
      final realStates = DriftEpisodeStateRepository(db);
      Future<LocalFile> add(String name) async {
        final src = File('${scratch.path}/$name.mp3')
          ..writeAsBytesSync([
            for (var i = 0; i < 8; i++) ...[
              0xff,
              0xfb,
              0x90,
              0,
              ...List.filled(413, 0),
            ],
          ]);
        return real.import(src.path);
      }

      final done = await add('done');
      final kept = await add('kept');
      final fresh = await add('fresh');
      await realStates.markPlayed(localFilesFeedUrl, done.id);
      await realStates.markPlayed(localFilesFeedUrl, kept.id);
      final sweeper = MyFilesAutoDelete(
        library: real,
        states: realStates,
        store: SettingsAutoDeleteStore(db),
        player: player,
        clock: DateTime.now,
      );
      addTearDown(sweeper.dispose);
      await SettingsAutoDeleteStore(db).writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      );
      await sweeper.keep(kept.id);

      await sweeper.run();

      expect(await real.get(done.id), isNull);
      expect(File(done.path).existsSync(), isFalse);
      expect(
        await realStates.get(localFilesFeedUrl, done.id),
        const EpisodeState(),
      );
      expect(await real.get(kept.id), isNotNull);
      expect(File(kept.path).existsSync(), isTrue);
      expect(await real.get(fresh.id), isNotNull);
      expect(File(fresh.path).existsSync(), isTrue);
    });
  });
  group('fail closed', () {
    test('corrupt marks: a pass deletes nothing and writes nothing', () async {
      library.add(file('f', addedAt: now.subtract(day * 400)));
      seedPlayed('f', now.subtract(day * 300));
      build(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
        marks: const AutoDeleteMarks.corrupt(),
      );
      await service.run();
      await service.updateWarnings();
      expect(library.deleted, isEmpty);
      expect(store.markWrites, 0);
      expect((await store.readMarks()).corrupt, isTrue);
    });

    test('a stored warning from before the file existed is replaced by a new '
        'one and does not delete', () async {
      library.add(file('f', addedAt: now.subtract(day * 100)));
      build(
        settings: const AutoDeleteSettings(
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
        marks: AutoDeleteMarks(
          warned: {'f': DateTime.fromMicrosecondsSinceEpoch(0, isUtc: true)},
        ),
      );
      await service.run();
      expect(library.deleted, isEmpty);
      expect((await store.readMarks()).warned, {'f': now});
    });

    test('leaving the list drops the mark in the same pass', () async {
      library.add(file('f', addedAt: now.subtract(day * 100)));
      build(
        settings: const AutoDeleteSettings(
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
      );
      await service.updateWarnings();
      expect((await store.readMarks()).warned, {'f': now});
      states.seed(
        localFilesFeedUrl,
        'f',
        const EpisodeState(position: Duration(minutes: 1)),
      );
      await service.updateWarnings();
      expect((await store.readMarks()).warned, isEmpty);
      states.seed(localFilesFeedUrl, 'f', const EpisodeState());
      now = now.add(day * 3);
      await service.updateWarnings();
      expect((await store.readMarks()).warned, {'f': now});
    });
  });
  group('what the screen saw leave the list', () {
    const s30 = AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays);

    test(
      'its mark goes first, so a file that came back starts a new window',
      () async {
        library.add(file('f', addedAt: now.subtract(day * 100)));
        final old = now.subtract(day * 6);
        build(
          settings: s30,
          marks: AutoDeleteMarks(warned: {'f': old}),
        );
        // Still in the list when the pass looks (it came back), but the screen
        // saw it leave.
        await service.updateWarnings(left: {'f'});
        expect((await store.readMarks()).warned, {'f': now});
        now = now.add(day * 7).subtract(const Duration(microseconds: 1));
        await service.run();
        expect(library.deleted, isEmpty);
      },
    );

    test('without it the mark of a file that is still listed stays', () async {
      library.add(file('f', addedAt: now.subtract(day * 100)));
      final old = now.subtract(day * 6);
      build(
        settings: s30,
        marks: AutoDeleteMarks(warned: {'f': old}),
      );
      await service.updateWarnings();
      expect((await store.readMarks()).warned, {'f': old});
    });
  });

  group('reset of unreadable marks', () {
    test(
      'every file there is counts as kept, and a later file does not',
      () async {
        library
          ..add(file('a', addedAt: now.subtract(day * 100)))
          ..add(file('b', addedAt: now.subtract(day * 100)));
        build(
          settings: const AutoDeleteSettings(
            unplayed: UnplayedFilesRule.afterThirtyDays,
          ),
          marks: const AutoDeleteMarks.corrupt(),
        );
        await service.resetMarks();
        final marks = await store.readMarks();
        expect(marks.corrupt, isFalse);
        expect(marks.kept, {'a', 'b'});
        library.add(file('c', addedAt: now.subtract(day * 100)));
        await service.updateWarnings();
        expect((await store.readMarks()).warned.keys, ['c']);
        expect(library.deleted, isEmpty);
      },
    );
  });
}
