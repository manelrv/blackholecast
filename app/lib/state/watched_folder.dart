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

/// What a scan or a choice did: files added, and a problem to tell the user.
class WatchedFolderScanResult {
  const WatchedFolderScanResult({this.added = 0, this.problem});

  final int added;
  final WatchedFolderProblem? problem;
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
/// Each document id is remembered per folder once it was imported or refused
/// as not audio, whatever happens to the copy afterwards: a file deleted from
/// My files, or a folder chosen again after "Stop watching", does not bring it
/// back. A file that could not be read is not remembered (tried again at the
/// next scan), and neither is one modified in the last [settle] (still being
/// downloaded or written; the scan after it settles takes it). A file changed
/// after it was imported is not imported again (that would duplicate it).
class WatchedFolderController extends AsyncNotifier<WatchedFolderState> {
  /// A file modified more recently than this is left for the next scan.
  static const settle = Duration(seconds: 30);

  bool _scanning = false;

  WatchedFolderPlatform get _platform =>
      ref.read(watchedFolderPlatformProvider);
  WatchedFolderStore get _store => ref.read(watchedFolderStoreProvider);

  @override
  Future<WatchedFolderState> build() async {
    if (!ref.watch(watchedFolderPlatformProvider).available) {
      return const WatchedFolderState();
    }
    final store = ref.watch(watchedFolderStoreProvider);
    return WatchedFolderState(
      folder: await store.read(),
      problem: await store.readProblem(),
    );
  }

  /// Asks the system for a folder, remembers it (giving back the permission of
  /// the one it replaces) and scans it.
  Future<WatchedFolderScanResult> choose() async {
    final WatchedFolder? picked;
    try {
      picked = await _platform.pick();
    } on WatchedFolderException catch (e) {
      return WatchedFolderScanResult(problem: e.problem);
    }
    if (picked == null) return const WatchedFolderScanResult();
    final previous = (await future).folder;
    await _store.write(picked);
    await _store.writeProblem(null);
    state = AsyncData(WatchedFolderState(folder: picked));
    if (previous != null && previous.uri != picked.uri) {
      await _platform.release(previous.uri);
    }
    return scan();
  }

  /// Stops watching: gives back the permission and forgets the folder. What
  /// was imported stays remembered for that folder.
  Future<void> stop() async {
    final folder = (await future).folder;
    if (folder == null) return;
    await _platform.release(folder.uri);
    await _store.write(null);
    await _store.writeProblem(null);
    state = const AsyncData(WatchedFolderState());
  }

  /// Copies the audio of the folder that is new. Never throws: a scan is
  /// background work. A revoked permission or a missing folder turns the
  /// setting off and is returned as the problem.
  Future<WatchedFolderScanResult> scan() async {
    if (_scanning || !_platform.available) {
      return const WatchedFolderScanResult();
    }
    _scanning = true;
    try {
      return await _scan();
    } on Object {
      return const WatchedFolderScanResult();
    } finally {
      _scanning = false;
    }
  }

  Future<WatchedFolderScanResult> _scan() async {
    final folder = (await future).folder;
    if (folder == null) return const WatchedFolderScanResult();
    final List<WatchedEntry> entries;
    try {
      entries = await _platform.list(folder.uri);
    } on WatchedFolderException catch (e) {
      if (e.problem == WatchedFolderProblem.pickFailed) {
        return const WatchedFolderScanResult();
      }
      return _turnOff(folder, e.problem);
    }
    final done = await _store.imported(folder.uri);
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
    if (fresh.isEmpty || ref.read(myFilesImportProvider).running) {
      return const WatchedFolderScanResult();
    }
    final outcomes = await ref.read(myFilesImportProvider.notifier).importFiles(
      [for (final e in fresh) PickedAudio(path: null, name: e.name)],
      stage: (i) => _platform.stage(folder.uri, fresh[i].id),
    );
    // Another import was running: nothing was copied or remembered.
    if (outcomes.length != fresh.length) return const WatchedFolderScanResult();
    final handled = <String, int>{};
    var added = 0;
    for (final (i, outcome) in outcomes.indexed) {
      if (outcome == null) added++;
      if (outcome != LocalFileImportFailure.unreadable) {
        handled[fresh[i].id] = fresh[i].lastModified;
      }
    }
    if (handled.isNotEmpty) await _store.markImported(folder.uri, handled);
    return WatchedFolderScanResult(added: added);
  }

  Future<WatchedFolderScanResult> _turnOff(
    WatchedFolder folder,
    WatchedFolderProblem problem,
  ) async {
    await _platform.release(folder.uri);
    await _store.write(null);
    await _store.writeProblem(problem);
    state = AsyncData(WatchedFolderState(problem: problem));
    return WatchedFolderScanResult(problem: problem);
  }

  static bool _isAudioName(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 &&
        localFileExtensions.contains(name.substring(dot + 1).toLowerCase());
  }
}
