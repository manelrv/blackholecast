import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local_files/watched_folder_store.dart';
import '../domain/local_file_picker.dart';
import '../domain/local_files.dart';
import '../domain/watched_folder.dart';
import 'my_files.dart';
import 'providers.dart';

/// The system tree picker and the content resolver; none off Android. The app
/// bootstrap provides the real one where `PlatformServices.watchedFolder`.
final watchedFolderPlatformProvider = Provider<WatchedFolderPlatform>(
  (ref) => const NoWatchedFolderPlatform(),
);

/// Where the chosen folder and what was imported from it are kept: the
/// device's settings table.
final watchedFolderStoreProvider = Provider<WatchedFolderStore>(
  (ref) => SettingsWatchedFolderStore(ref.watch(databaseProvider)),
);

/// The clock the "still being written" rule reads.
final watchedFolderClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The watched folder as the UI shows it.
class WatchedFolderState {
  const WatchedFolderState({this.folder, this.problem});

  /// The folder being watched; null when none.
  final WatchedFolder? folder;

  /// Why watching was turned off, until a folder is chosen again.
  final WatchedFolderProblem? problem;
}

/// What a scan or a choice did: files added, files refused for good (not
/// audio, too large) or not read this time, and a problem to tell the user.
class WatchedFolderScanResult {
  const WatchedFolderScanResult({
    this.added = 0,
    this.refused = 0,
    this.problem,
  });

  final int added;

  /// Files not added: refused for good, or that could not be read this time.
  final int refused;
  final WatchedFolderProblem? problem;

  bool get notable => added > 0 || refused > 0 || problem != null;
}

/// A result worth telling the user, whatever started the scan (start, resume,
/// choosing, the retry after a busy import). `WatchedFolderAutomation` shows it
/// on the current route; [id] tells two equal results apart.
class WatchedFolderNotice {
  const WatchedFolderNotice(this.id, this.result);

  final int id;
  final WatchedFolderScanResult result;
}

final watchedFolderNoticeProvider =
    NotifierProvider<WatchedFolderNoticeNotifier, WatchedFolderNotice?>(
      WatchedFolderNoticeNotifier.new,
    );

class WatchedFolderNoticeNotifier extends Notifier<WatchedFolderNotice?> {
  var _next = 0;

  @override
  WatchedFolderNotice? build() => null;

  void publish(WatchedFolderScanResult result) =>
      state = WatchedFolderNotice(_next++, result);
}

final watchedFolderProvider =
    AsyncNotifierProvider<WatchedFolderController, WatchedFolderState>(
      WatchedFolderController.new,
    );

/// The Android watched folder (I42, S2, T7): the user chooses a folder, and on
/// every [scan] (app start and resume) the audio files directly inside it
/// (one level: subfolders are not entered, so a scan stays one query and
/// nothing deeper is surprising) that were not handled before are copied
/// through the My files import.
///
/// Each document id is remembered per folder as soon as its file is added or
/// refused as not audio, whatever happens to the copy afterwards: a file deleted
/// from My files, a folder chosen again after "Stop watching", or an import cut
/// short does not bring it back or repeat it. A file that could not be read is
/// not remembered (tried again at the next scan), and neither is one modified
/// in the last [settle] (still being downloaded or written; the scan after it
/// settles takes it). A file changed after it was imported is not imported
/// again (that would duplicate it).
///
/// Every choice, stop or turn-off starts a new *generation*: a scan that began
/// under an older one drops its result (success or failure) and stages nothing
/// more, so it can never touch the folder chosen after it.
class WatchedFolderController extends AsyncNotifier<WatchedFolderState> {
  /// A file modified more recently than this is left for the next scan.
  static const settle = Duration(seconds: 30);

  var _generation = 0;

  /// The tail of the writes that change which folder is watched (choose's
  /// commit, stop, turn-off): they run one at a time, and each re-checks its
  /// ownership after waiting its turn.
  Future<void> _lock = Future.value();
  int? _scanning;
  var _retryWhenIdle = false;

  Future<T> _exclusive<T>(Future<T> Function() body) {
    final result = _lock.then((_) => body());
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  WatchedFolderPlatform get _platform =>
      ref.read(watchedFolderPlatformProvider);
  WatchedFolderStore get _store => ref.read(watchedFolderStoreProvider);

  @override
  Future<WatchedFolderState> build() async {
    // A scan that found another import running tries again when it ends.
    ref.listen(myFilesImportProvider, (previous, next) {
      if (_retryWhenIdle && previous?.running == true && !next.running) {
        _retryWhenIdle = false;
        unawaited(scan());
      }
    });
    if (!ref.watch(watchedFolderPlatformProvider).available) {
      return const WatchedFolderState();
    }
    final store = ref.watch(watchedFolderStoreProvider);
    return WatchedFolderState(
      folder: await store.read(),
      problem: await store.readProblem(),
    );
  }

  /// Asks the system for a folder. When it already holds audio that was not
  /// handled, [addExisting] is asked what to do with it: true copies it, false
  /// only watches for what comes later (the files there now are remembered as
  /// handled, even those still being written), null cancels the choice (the
  /// new permission is given back). Without [addExisting] the existing audio
  /// is copied. Then the folder is remembered (giving back the permission of
  /// the one it replaces) and scanned.
  Future<WatchedFolderScanResult> choose({
    Future<bool?> Function(WatchedFolder folder, int existing)? addExisting,
  }) async {
    final WatchedFolder? picked;
    try {
      picked = await _platform.pick();
    } on WatchedFolderException catch (e) {
      return _publish(WatchedFolderScanResult(problem: e.problem));
    }
    if (picked == null) return const WatchedFolderScanResult();
    final List<WatchedEntry> entries;
    try {
      entries = await _platform.list(picked.uri);
    } on WatchedFolderException {
      await _discard(picked);
      return _publish(
        const WatchedFolderScanResult(problem: WatchedFolderProblem.pickFailed),
      );
    }
    final done = await _store.imported(picked.uri);
    final existing = [
      for (final e in entries)
        if (_isAudioName(e.name) && !done.containsKey(e.id)) e,
    ];
    var copyExisting = true;
    if (existing.isNotEmpty && addExisting != null) {
      final answer = await addExisting(picked, existing.length);
      if (answer == null) {
        await _discard(picked);
        return const WatchedFolderScanResult();
      }
      copyExisting = answer;
    }
    // The decision is made; the rest changes the watch, one change at a time.
    // The choice is committed first (the Only-new ledger, then the stored
    // folder) and published only after that succeeded: a failure leaves the
    // previous watch exactly as it was.
    final target = picked;
    final finished = await _exclusive<WatchedFolderScanResult?>(() async {
      final previous = state.value?.folder;
      final started = _generation;
      try {
        if (!copyExisting) {
          await _store.markImported(target.uri, {
            for (final e in existing) e.id: e.lastModified,
          });
        }
        await _store.write(target);
        await _store.writeProblem(null);
      } on Object {
        await _bestEffort(() => _store.write(previous));
        if (previous?.uri != target.uri) {
          await _bestEffort(() => _platform.release(target.uri));
        }
        return _publish(
          const WatchedFolderScanResult(
            problem: WatchedFolderProblem.pickFailed,
          ),
        );
      }
      if (_generation != started) {
        // A stop (or a turn-off) came while this was writing: it wins, and its
        // own turn clears what was just stored.
        if (previous?.uri != target.uri) {
          await _bestEffort(() => _platform.release(target.uri));
        }
        return const WatchedFolderScanResult();
      }
      _generation++;
      state = AsyncData(WatchedFolderState(folder: target));
      if (previous != null && previous.uri != target.uri) {
        await _platform.release(previous.uri);
      }
      return null;
    });
    // Outside the lock: a scan may need it (a turn-off).
    return finished ?? scan();
  }

  Future<void> _bestEffort(Future<void> Function() body) async {
    try {
      await body();
    } on Object {
      // Cleanup after a failure: nothing more to do about it.
    }
  }

  /// Gives back the permission of a folder that was picked but not kept,
  /// unless it is the one being watched.
  Future<void> _discard(WatchedFolder picked) => _exclusive(() async {
    final current = (await future).folder;
    if (current?.uri != picked.uri) await _platform.release(picked.uri);
  });

  /// Stops watching: gives back the permission and forgets the folder. What
  /// was imported stays remembered for that folder.
  Future<void> stop() async {
    final folder = (await future).folder;
    if (folder == null) return;
    // In one synchronous step: the old watch is over for everyone who looks (a
    // scan that starts now sees no folder; one running is stale). The release
    // and the writes follow, in turn.
    _generation++;
    state = const AsyncData(WatchedFolderState());
    await _exclusive(() async {
      await _platform.release(folder.uri);
      // A folder chosen while this waited is not ours to forget.
      if (state.value?.folder == null) {
        await _store.write(null);
        await _store.writeProblem(null);
      }
    });
  }

  /// Copies the audio of the folder that is new. Never throws: a scan is
  /// background work. A revoked permission or a missing folder turns the
  /// setting off and is returned as the problem. What is worth telling is also
  /// published ([watchedFolderNoticeProvider]).
  Future<WatchedFolderScanResult> scan() async {
    if (!_platform.available) return const WatchedFolderScanResult();
    // Loaded before the snapshot, which must not wait for anything; a failed
    // settings read is nothing to scan.
    try {
      if (state.value == null) await future;
    } on Object {
      return const WatchedFolderScanResult();
    }
    // The folder and its generation, taken together: a watch that is being
    // stopped or replaced has already changed both.
    final folder = state.value?.folder;
    final generation = _generation;
    if (folder == null || _scanning == generation) {
      return const WatchedFolderScanResult();
    }
    _scanning = generation;
    var result = const WatchedFolderScanResult();
    try {
      result = await _scan(generation, folder);
    } on Object {
      // Nothing to report: the next scan tries again.
    } finally {
      if (_scanning == generation) _scanning = null;
    }
    return _publish(result);
  }

  WatchedFolderScanResult _publish(WatchedFolderScanResult result) {
    if (result.notable && ref.mounted) {
      ref.read(watchedFolderNoticeProvider.notifier).publish(result);
    }
    return result;
  }

  bool _stale(int generation) => generation != _generation;

  Future<WatchedFolderScanResult> _scan(
    int generation,
    WatchedFolder folder,
  ) async {
    const nothing = WatchedFolderScanResult();
    final List<WatchedEntry> entries;
    try {
      entries = await _platform.list(folder.uri);
    } on WatchedFolderException catch (e) {
      if (_stale(generation) || e.problem == WatchedFolderProblem.pickFailed) {
        return nothing;
      }
      return _turnOff(generation, folder, e.problem);
    }
    if (_stale(generation)) return nothing;
    final done = await _store.imported(folder.uri);
    if (_stale(generation)) return nothing;
    final settled = ref
        .read(watchedFolderClockProvider)()
        .subtract(settle)
        .millisecondsSinceEpoch;
    final fresh =
        [
          for (final e in entries)
            if (_isAudioName(e.name) &&
                !done.containsKey(e.id) &&
                e.lastModified <= settled)
              e,
        ]..sort((a, b) {
          final byTime = a.lastModified.compareTo(b.lastModified);
          return byTime != 0 ? byTime : a.name.compareTo(b.name);
        });
    if (fresh.isEmpty) return nothing;
    if (ref.read(myFilesImportProvider).running) {
      _retryWhenIdle = true;
      return nothing;
    }
    WatchedFolderProblem? lostAccess;
    var failed = 0;
    final guard = ref.read(incomingAudioGuardProvider);
    final outcomes = await ref
        .read(myFilesImportProvider.notifier)
        .importFiles(
          [for (final e in fresh) PickedAudio(path: null, name: e.name)],
          isCurrent: () => !_stale(generation) && lostAccess == null,
          stage: (i) async {
            if (_stale(generation) || lostAccess != null) {
              throw const ImportSkipped();
            }
            final String path;
            try {
              path = await _platform.stage(folder.uri, fresh[i].id);
            } on WatchedFolderException catch (e) {
              lostAccess = e.problem;
              throw const ImportSkipped();
            }
            if (_stale(generation)) {
              await guard.delete(path);
              throw const ImportSkipped();
            }
            return path;
          },
          // The ledger entry commits with the row of the file (one database
          // transaction): an interruption cannot leave a file without it, and
          // a ledger failure rolls the import back.
          inTransaction: (i) => _store.markImported(folder.uri, {
            fresh[i].id: fresh[i].lastModified,
          }),
          onFileDone: (i, outcome) async {
            if (outcome == null) return;
            // Not added: reported. Refused for good (not audio, too large) it
            // is also remembered; one that could not be read is tried again.
            failed++;
            if (outcome != LocalFileImportFailure.unreadable) {
              await _store.markImported(folder.uri, {
                fresh[i].id: fresh[i].lastModified,
              });
            }
          },
        );
    // Another import was running: nothing was copied or remembered.
    if (outcomes.length != fresh.length) {
      _retryWhenIdle = true;
      return nothing;
    }
    if (_stale(generation)) return nothing;
    final added = outcomes.where((o) => o == null).length;
    final problem = lostAccess;
    if (problem != null) {
      final off = await _turnOff(generation, folder, problem);
      return WatchedFolderScanResult(
        added: added,
        refused: failed,
        problem: off.problem,
      );
    }
    return WatchedFolderScanResult(added: added, refused: failed);
  }

  Future<WatchedFolderScanResult> _turnOff(
    int generation,
    WatchedFolder folder,
    WatchedFolderProblem problem,
  ) => _exclusive(() async {
    // Waited for its turn: a stop or a new choice may have come first.
    if (_stale(generation)) return const WatchedFolderScanResult();
    _generation++;
    state = AsyncData(WatchedFolderState(problem: problem));
    await _platform.release(folder.uri);
    await _store.write(null);
    await _store.writeProblem(problem);
    return WatchedFolderScanResult(problem: problem);
  });

  static bool _isAudioName(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 &&
        localFileExtensions.contains(name.substring(dot + 1).toLowerCase());
  }
}
