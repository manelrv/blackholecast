import 'dart:async';

import 'package:blackholecast/data/local_files/incoming_audio_guard.dart';
import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/watched_folder.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/watched_folder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_local_files.dart';
import '../support/fake_watched_folder.dart';
import '../support/staging_area.dart';

const _tree = WatchedFolder(uri: 'content://tree/Music', name: 'Music');
final _now = DateTime.utc(2026, 12, 20, 12);
final _old = _now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch;
final _fresh = _now.subtract(const Duration(seconds: 5)).millisecondsSinceEpoch;

WatchedEntry _doc(String id, String name, {int? modified}) =>
    WatchedEntry(id: id, name: name, lastModified: modified ?? _old);

void main() {
  late StagingArea area;
  late FakeWatchedFolderPlatform platform;
  late MemoryWatchedFolderStore store;
  late FakeLocalFileLibrary library;

  ProviderContainer build({bool available = true, IncomingAudioGuard? guard}) {
    area = StagingArea.create();
    platform = FakeWatchedFolderPlatform(available: available, area: area)
      ..picked = _tree;
    store = MemoryWatchedFolderStore();
    library = FakeLocalFileLibrary();
    final c = ProviderContainer(
      overrides: [
        watchedFolderPlatformProvider.overrideWithValue(platform),
        watchedFolderStoreProvider.overrideWithValue(store),
        watchedFolderClockProvider.overrideWithValue(() => _now),
        localFileLibraryProvider.overrideWithValue(library),
        importFolderStoreProvider.overrideWithValue(MemoryImportFolderStore()),
        incomingAudioGuardProvider.overrideWithValue(guard ?? area.guard),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<WatchedFolderController> controller(ProviderContainer c) async {
    await c.read(watchedFolderProvider.future);
    return c.read(watchedFolderProvider.notifier);
  }

  group('choosing the folder', () {
    test('stores the folder and adds the audio already in it', () async {
      final c = build();
      platform.entries.addAll([
        _doc('d1', 'one.mp3'),
        _doc('d2', 'two.flac'),
        _doc('d3', 'cover.jpg'),
        _doc('d4', 'notes.txt'),
      ]);
      final result = await (await controller(c)).choose();
      expect(result.added, 2);
      expect(store.folder, _tree);
      expect(library.imported, ['one.mp3', 'two.flac']);
      expect(c.read(watchedFolderProvider).value!.folder, _tree);
      expect(platform.staged.map((s) => s.$2), ['d1', 'd2']);
    });

    test('a cancelled picker changes nothing', () async {
      final c = build();
      platform.picked = null;
      final result = await (await controller(c)).choose();
      expect(result.added, 0);
      expect(store.folder, isNull);
      expect(platform.listed, isEmpty);
    });

    test('a folder that cannot be used is reported and not stored', () async {
      final c = build();
      platform.pickError = const WatchedFolderException(
        WatchedFolderProblem.pickFailed,
      );
      final result = await (await controller(c)).choose();
      expect(result.problem, WatchedFolderProblem.pickFailed);
      expect(store.folder, isNull);
      expect(store.problem, isNull);
    });

    test('choosing another folder releases the first one', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      platform.picked = const WatchedFolder(
        uri: 'content://tree/Other',
        name: 'Other',
      );
      await controller0.choose();
      expect(platform.released, [_tree.uri]);
      expect(store.folder!.uri, 'content://tree/Other');
    });

    test('choosing the same folder again does not release it', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      await controller0.choose();
      expect(platform.released, isEmpty);
    });

    test('a new choice clears the explanation of an earlier problem', () async {
      final c = build();
      store.problem = WatchedFolderProblem.revoked;
      final controller0 = await controller(c);
      expect(
        c.read(watchedFolderProvider).value!.problem,
        WatchedFolderProblem.revoked,
      );
      await controller0.choose();
      expect(store.problem, isNull);
      expect(c.read(watchedFolderProvider).value!.problem, isNull);
    });
  });

  group('the audio already in the chosen folder', () {
    setUp(() {});

    test('the user is asked with the folder and the count; Add all copies '
        'them', () async {
      final c = build();
      platform.entries.addAll([_doc('d1', 'one.mp3'), _doc('d2', 'two.mp3')]);
      WatchedFolder? askedFolder;
      int? askedCount;
      final result = await (await controller(c)).choose(
        addExisting: (folder, count) async {
          askedFolder = folder;
          askedCount = count;
          return true;
        },
      );
      expect(askedFolder, _tree);
      expect(askedCount, 2);
      expect(result.added, 2);
      expect(library.imported, ['one.mp3', 'two.mp3']);
    });

    test('Only new from now on records every present document, even one still '
        'settling, and copies none', () async {
      final c = build();
      platform.entries.addAll([
        _doc('d1', 'one.mp3'),
        _doc('d2', 'writing.mp3', modified: _fresh),
        _doc('d3', 'cover.jpg'),
      ]);
      final controller0 = await controller(c);
      final result = await controller0.choose(
        addExisting: (_, _) async => false,
      );
      expect(result.added, 0);
      expect(store.folder, _tree);
      expect(store.ledger[_tree.uri]!.keys, unorderedEquals(['d1', 'd2']));
      expect(platform.staged, isEmpty);
      // Later scans take only what appeared after the choice.
      platform.entries.add(_doc('d4', 'later.mp3'));
      final later = await controller0.scan();
      expect(later.added, 1);
      expect(library.imported, ['later.mp3']);
    });

    test('no question when the folder holds no audio', () async {
      final c = build();
      platform.entries.add(_doc('d3', 'cover.jpg'));
      var asked = false;
      await (await controller(c)).choose(
        addExisting: (_, _) async {
          asked = true;
          return true;
        },
      );
      expect(asked, isFalse);
      expect(store.folder, _tree);
    });

    test('dismissing the question cancels: the new grant is released and the '
        'old folder is kept', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      platform.released.clear();
      platform.picked = const WatchedFolder(
        uri: 'content://tree/Other',
        name: 'Other',
      );
      platform.entries.add(_doc('d1', 'one.mp3'));
      final result = await controller0.choose(
        addExisting: (_, _) async => null,
      );
      expect(result.added, 0);
      expect(store.folder, _tree);
      expect(platform.released, ['content://tree/Other']);
    });

    test('dismissing the question on the folder already watched keeps its '
        'grant', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      platform.entries.add(_doc('d1', 'one.mp3'));
      await controller0.choose(addExisting: (_, _) async => null);
      expect(platform.released, isEmpty);
      expect(store.folder, _tree);
    });
  });

  group('scanning', () {
    Future<WatchedFolderController> watching(ProviderContainer c) async {
      final controller0 = await controller(c);
      await controller0.choose();
      platform.staged.clear();
      library.imported.clear();
      return controller0;
    }

    test('adds only what is new, never a file twice', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      final controller0 = await watching(c);
      platform.entries.add(_doc('d2', 'two.mp3'));
      final first = await controller0.scan();
      expect(first.added, 1);
      expect(library.imported, ['two.mp3']);
      final second = await controller0.scan();
      expect(second.added, 0);
      expect(library.imported, ['two.mp3']);
    });

    test('a file deleted from My files is not imported again', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      final controller0 = await watching(c);
      await controller0.scan();
      await library.delete('new0');
      final again = await controller0.scan();
      expect(again.added, 0);
      expect(library.imported, isEmpty);
    });

    test('a file that is not audio by content is remembered, not retried, '
        'and counted as refused', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'fake.mp3'));
      final controller0 = await controller(c);
      library.unsupportedNames.add('fake.mp3');
      final result = await controller0.choose();
      expect(result.refused, 1);
      expect(store.ledger[_tree.uri]!.keys, contains('d1'));
      platform.staged.clear();
      await controller0.scan();
      expect(platform.staged, isEmpty);
    });

    test(
      'a file too large to copy is remembered and counted as refused',
      () async {
        final c = build();
        platform.entries.add(_doc('d1', 'huge.wav'));
        platform.stageErrors['d1'] = const LocalFileImportException(
          LocalFileImportFailure.tooLarge,
        );
        final result = await (await controller(c)).choose();
        expect(result.refused, 1);
        expect(store.ledger[_tree.uri]!.keys, contains('d1'));
      },
    );

    test('a file that could not be read is tried again next time', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      platform.stageErrors['d1'] = const LocalFileImportException(
        LocalFileImportFailure.unreadable,
      );
      final controller0 = await controller(c);
      final first = await controller0.choose();
      expect(first.added, 0);
      // Reported, but not remembered: the next scan tries again.
      expect(first.refused, 1);
      expect(store.ledger[_tree.uri] ?? {}, isEmpty);
      platform.stageErrors.clear();
      final second = await controller0.scan();
      expect(second.added, 1);
    });

    test('a file still being written waits for the next scan', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'new.mp3', modified: _fresh));
      final controller0 = await controller(c);
      final first = await controller0.choose();
      expect(first.added, 0);
      expect(platform.staged, isEmpty);
    });

    test('a revoked permission turns it off and says why', () async {
      final c = build();
      final controller0 = await watching(c);
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.revoked,
      );
      final result = await controller0.scan();
      expect(result.problem, WatchedFolderProblem.revoked);
      expect(result.added, 0);
      expect(store.folder, isNull);
      expect(store.problem, WatchedFolderProblem.revoked);
      expect(platform.released, [_tree.uri]);
      final state = c.read(watchedFolderProvider).value!;
      expect(state.folder, isNull);
      expect(state.problem, WatchedFolderProblem.revoked);
      platform.listError = null;
      platform.listed.clear();
      await controller0.scan();
      expect(platform.listed, isEmpty);
    });

    test('a revocation in the middle of copying turns it off with the reason '
        'and releases the grant', () async {
      final c = build();
      platform.entries.addAll([_doc('d1', 'one.mp3'), _doc('d2', 'two.mp3')]);
      platform.stageErrors['d1'] = const WatchedFolderException(
        WatchedFolderProblem.revoked,
      );
      final result = await (await controller(c)).choose();
      expect(result.problem, WatchedFolderProblem.revoked);
      expect(store.folder, isNull);
      expect(store.problem, WatchedFolderProblem.revoked);
      expect(platform.released, [_tree.uri]);
      // The second document is not even tried once the grant is gone.
      expect(platform.staged.map((s) => s.$2), ['d1']);
      expect(library.imported, isEmpty);
    });

    test('a missing folder turns it off and says why', () async {
      final c = build();
      final controller0 = await watching(c);
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.missing,
      );
      final result = await controller0.scan();
      expect(result.problem, WatchedFolderProblem.missing);
      expect(store.folder, isNull);
      expect(store.problem, WatchedFolderProblem.missing);
    });

    test('with no folder chosen nothing is listed', () async {
      final c = build();
      final result = await (await controller(c)).scan();
      expect(result.added, 0);
      expect(platform.listed, isEmpty);
    });

    test('where the platform has no folder access nothing happens', () async {
      final c = build(available: false);
      store.folder = _tree;
      final result = await (await controller(c)).scan();
      expect(result.added, 0);
      expect(platform.listed, isEmpty);
    });

    test('a busy import skips the scan and a retry runs when it ends, with no '
        'one calling scan again', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      store.folder = _tree;
      final controller0 = await controller(c);
      library.hold = Completer<void>();
      final other = c.read(myFilesImportProvider.notifier).importFiles([
        const PickedAudio(path: '/x/other.mp3', name: 'other.mp3'),
      ]);
      await Future<void>.delayed(Duration.zero);
      final skipped = await controller0.scan();
      expect(skipped.added, 0);
      expect(platform.staged, isEmpty);
      library.hold!.complete();
      await other;
      await pumpEventQueue();
      expect(library.imported, ['other.mp3', 'one.mp3']);
    });

    test('a platform error other than revoked/missing is not fatal', () async {
      final c = build();
      final controller0 = await watching(c);
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.pickFailed,
      );
      final result = await controller0.scan();
      expect(result.added, 0);
      expect(result.problem, isNull);
      expect(store.folder, _tree);
    });

    test('each document is remembered as soon as its file is added, not when '
        'the batch ends', () async {
      final c = build();
      platform.entries.addAll([_doc('d1', 'one.mp3'), _doc('d2', 'two.mp3')]);
      platform.stageGates['d2'] = Completer<void>();
      final controller0 = await controller(c);
      final choosing = controller0.choose();
      await pumpEventQueue();
      // d2 is still being staged: the app could be killed here.
      expect(library.imported, ['one.mp3']);
      expect(store.ledger[_tree.uri]!.keys, ['d1']);
      platform.stageGates['d2']!.complete();
      await choosing;
      expect(store.ledger[_tree.uri]!.keys, unorderedEquals(['d1', 'd2']));
    });
  });

  group('what a scan does at the import boundary', () {
    test('Stop during scratch verification prevents the old import', () async {
      final verifying = Completer<void>();
      final resume = Completer<void>();
      final c = build(
        guard: IncomingAudioGuard(() async {
          if (!verifying.isCompleted) verifying.complete();
          await resume.future;
          return area.dir.path;
        }),
      );
      store.folder = _tree;
      platform.entries.add(_doc('d1', 'one.mp3'));

      final watcher = await controller(c);
      final scan = watcher.scan();
      await verifying.future;
      await watcher.stop();
      resume.complete();
      await scan;

      expect(library.imported, isEmpty);
      expect(store.ledger[_tree.uri] ?? {}, isEmpty);
      expect(area.dir.listSync(), isEmpty);
    });

    test('the ledger entry is written with the commit of the file: a ledger '
        'failure rolls the import back and the file is tried again', () async {
      final c = build();
      store.folder = _tree;
      platform.entries.add(_doc('d1', 'one.mp3'));
      final watcher = await controller(c);
      store.failMark = true;
      final failed = await watcher.scan();
      expect(failed.added, 0);
      expect(library.imported, isEmpty);
      expect(area.dir.listSync(), isEmpty);
      store.failMark = false;
      final again = await watcher.scan();
      expect(again.added, 1);
      expect(store.ledger[_tree.uri]!.keys, ['d1']);
    });

    test(
      'a turn-off cannot clear a folder chosen while it was releasing',
      () async {
        final c = build();
        store.folder = _tree;
        final watcher = await controller(c);
        platform.listError = const WatchedFolderException(
          WatchedFolderProblem.revoked,
        );
        platform.releaseGate = Completer<void>();
        final scanning = watcher.scan();
        await pumpEventQueue();
        expect(platform.listed, [_tree.uri]);
        const next = WatchedFolder(uri: 'content://tree/Next', name: 'Next');
        platform.listError = null;
        platform.picked = next;
        final choosing = watcher.choose();
        await pumpEventQueue();
        platform.releaseGate!.complete();
        await scanning;
        await choosing;
        expect(store.folder, next);
        expect(store.problem, isNull);
        expect(c.read(watchedFolderProvider).value!.folder, next);
      },
    );
  });

  test(
    'stopping a watch does not discard an independently queued share',
    () async {
      final c = build();
      store.folder = _tree;
      platform.entries.add(_doc('d1', 'watched.mp3'));
      final blocked = platform.stageGates['d1'] = Completer<void>();
      final watcher = await controller(c);
      final scan = watcher.scan();
      await pumpEventQueue();
      expect(platform.staged, [(_tree.uri, 'd1')]);

      await c.read(myFilesImportProvider.notifier).importFiles([
        PickedAudio(path: area.file('share.tmp').path, name: 'shared.mp3'),
      ], temporary: true);
      await watcher.stop();
      blocked.complete();
      await scan;

      expect(library.imported, ['shared.mp3']);
      expect(area.dir.listSync(), isEmpty);
    },
  );

  test('a resume during Stop cannot set a revoked warning', () async {
    final c = build();
    store.folder = _tree;
    final watcher = await controller(c);
    final releasing = platform.releaseGate = Completer<void>();
    final stopping = watcher.stop();
    await pumpEventQueue();

    platform.listError = const WatchedFolderException(
      WatchedFolderProblem.revoked,
    );
    final resuming = watcher.scan();
    await pumpEventQueue();
    releasing.complete();
    await stopping;

    expect((await resuming).problem, isNull);
    expect(store.folder, isNull);
    expect(store.problem, isNull);
    expect(platform.released, [_tree.uri]);
  });

  test('a turn-off that waited behind Stop writes nothing', () async {
    final c = build();
    store.folder = _tree;
    final watcher = await controller(c);
    platform.listError = const WatchedFolderException(
      WatchedFolderProblem.revoked,
    );
    final releasing = platform.releaseGate = Completer<void>();
    final scanning = watcher.scan();
    await pumpEventQueue();
    // The turn-off holds the lock, waiting for the release; Stop arrives.
    final stopping = watcher.stop();
    await pumpEventQueue();
    releasing.complete();
    await scanning;
    await stopping;
    expect(store.folder, isNull);
    expect(c.read(watchedFolderProvider).value!.folder, isNull);
    expect(platform.released, hasLength(1));
  });

  test(
    'a failed Only-new write does not activate the selected folder',
    () async {
      final c = build();
      platform.entries.add(_doc('d1', 'already-here.mp3'));
      final watcher = await controller(c);

      store.failMark = true;
      try {
        await watcher.choose(addExisting: (_, _) async => false);
      } on StateError {
        // The test store injects a ledger-write failure.
      }
      store.failMark = false;
      await watcher.scan();

      expect(store.folder, isNull);
      expect(c.read(watchedFolderProvider).value!.folder, isNull);
      expect(library.imported, isEmpty);
    },
  );

  test('a failed choice keeps the previous folder, gives the new grant back '
      'and says so', () async {
    final c = build();
    final watcher = await controller(c);
    await watcher.choose();
    platform.released.clear();
    platform.picked = const WatchedFolder(
      uri: 'content://tree/Other',
      name: 'Other',
    );
    platform.entries.add(_doc('d1', 'already-here.mp3'));
    store.failMark = true;
    final result = await watcher.choose(addExisting: (_, _) async => false);
    expect(result.problem, WatchedFolderProblem.pickFailed);
    expect(store.folder, _tree);
    expect(c.read(watchedFolderProvider).value!.folder, _tree);
    expect(platform.released, ['content://tree/Other']);
  });

  test('a settings read failure in scan is reported as nothing done, not '
      'thrown', () async {
    final c = build();
    store.failRead = true;
    final watcher = c.read(watchedFolderProvider.notifier);
    final result = await watcher.scan();
    expect(result.added, 0);
    expect(platform.listed, isEmpty);
  });

  group('a stale scan', () {
    test('a stale missing result cannot clear a replacement watch', () async {
      build();
      final platform = _DelayedFirstList();
      final isolated = ProviderContainer(
        overrides: [
          watchedFolderPlatformProvider.overrideWithValue(platform),
          watchedFolderStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(isolated.dispose);
      const next = WatchedFolder(uri: 'content://tree/Next', name: 'Next');
      store.folder = _tree;
      await isolated.read(watchedFolderProvider.future);
      final watcher = isolated.read(watchedFolderProvider.notifier);
      final oldScan = watcher.scan();
      await platform.started.future;
      await watcher.stop();
      platform.picked = next;
      final choose = watcher.choose();
      await Future<void>.delayed(Duration.zero);
      platform.answer.completeError(
        const WatchedFolderException(WatchedFolderProblem.missing),
      );
      await oldScan;
      await choose;
      expect(store.folder, next);
      expect(store.problem, isNull);
      expect(platform.listed, contains(next.uri));
      expect(platform.released, [_tree.uri]);
    });

    test('a stale success cannot touch the new choice, and nothing is staged '
        'after Stop', () async {
      final c = build();
      platform.entries.addAll([_doc('d1', 'one.mp3'), _doc('d2', 'two.mp3')]);
      platform.stageGates['d1'] = Completer<void>();
      store.folder = _tree;
      final controller0 = await controller(c);
      final scanning = controller0.scan();
      await pumpEventQueue();
      expect(platform.staged.map((s) => s.$2), ['d1']);
      await controller0.stop();
      platform.stageGates['d1']!.complete();
      final result = await scanning;
      await pumpEventQueue();
      // d2 was never staged, and the stopped watch stays stopped.
      expect(platform.staged.map((s) => s.$2), ['d1']);
      expect(store.folder, isNull);
      expect(result.problem, isNull);
    });

    test('choosing while a scan runs still scans the new folder', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      platform.stageGates['d1'] = Completer<void>();
      store.folder = _tree;
      final controller0 = await controller(c);
      final scanning = controller0.scan();
      await pumpEventQueue();
      const next = WatchedFolder(uri: 'content://tree/Next', name: 'Next');
      platform.picked = next;
      final choosing = controller0.choose();
      await pumpEventQueue();
      platform.stageGates['d1']!.complete();
      await scanning;
      final chosen = await choosing;
      await pumpEventQueue();
      expect(store.folder, next);
      expect(platform.listed, contains(next.uri));
      expect(chosen.problem, isNull);
    });
  });

  group('stopping', () {
    test('releases the permission and forgets the folder', () async {
      final c = build();
      final controller0 = await controller(c);
      await controller0.choose();
      await controller0.stop();
      expect(platform.released, [_tree.uri]);
      expect(store.folder, isNull);
      expect(c.read(watchedFolderProvider).value!.folder, isNull);
    });

    test('what was imported stays remembered for that folder', () async {
      final c = build();
      platform.entries.add(_doc('d1', 'one.mp3'));
      final controller0 = await controller(c);
      await controller0.choose();
      await controller0.stop();
      library.imported.clear();
      final again = await controller0.choose();
      expect(again.added, 0);
      expect(library.imported, isEmpty);
    });
  });
}

class _DelayedFirstList extends FakeWatchedFolderPlatform {
  final started = Completer<void>();
  final answer = Completer<List<WatchedEntry>>();
  @override
  Future<List<WatchedEntry>> list(String uri) {
    if (!started.isCompleted) {
      started.complete();
      return answer.future;
    }
    return super.list(uri);
  }
}
