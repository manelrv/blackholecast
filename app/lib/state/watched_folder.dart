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
/// audio, too large), and a problem to tell the user.
class WatchedFolderScanResult {
  const WatchedFolderScanResult({
    this.added = 0,
    this.refused = 0,
    this.problem,
  });

  final int added;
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
  int? _scanning;
  var _retryWhenIdle = false;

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
    final previous = (await future).folder;
    _generation++;
    if (!copyExisting) {
      await _store.markImported(picked.uri, {
        for (final e in existing) e.id: e.lastModified,
      });
    }
    await _store.write(picked);
    await _store.writeProblem(null);
    state = AsyncData(WatchedFolderState(folder: picked));
    if (previous != null && previous.uri != picked.uri) {
      await _platform.release(previous.uri);
    }
    return scan();
  }

  /// Gives back the permission of a folder that was picked but not kept,
  /// unless it is the one being watched.
  Future<void> _discard(WatchedFolder picked) async {
    final current = (await future).folder;
    if (current?.uri != picked.uri) await _platform.release(picked.uri);
  }

  /// Stops watching: gives back the permission and forgets the folder. What
  /// was imported stays remembered for that folder.
  Future<void> stop() async {
    final folder = (await future).folder;
    if (folder == null) return;
    _generation++;
    await _platform.release(folder.uri);
    await _store.write(null);
    await _store.writeProblem(null);
    state = const AsyncData(WatchedFolderState());
  }

  /// Copies the audio of the folder that is new. Never throws: a scan is
  /// background work. A revoked permission or a missing folder turns the
  /// setting off and is returned as the problem. What is worth telling is also
  /// published ([watchedFolderNoticeProvider]).
  Future<WatchedFolderScanResult> scan() async {
    if (!_platform.available) return const WatchedFolderScanResult();
    final generation = _generation;
    if (_scanning == generation) return const WatchedFolderScanResult();
    _scanning = generation;
    var result = const WatchedFolderScanResult();
    try {
      result = await _scan(generation);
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

  Future<WatchedFolderScanResult> _scan(int generation) async {
    const nothing = WatchedFolderScanResult();
    final folder = (await future).folder;
    if (folder == null || _stale(generation)) return nothing;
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
    var refused = 0;
    final guard = ref.read(incomingAudioGuardProvider);
    final outcomes = await ref
        .read(myFilesImportProvider.notifier)
        .importFiles(
          [for (final e in fresh) PickedAudio(path: null, name: e.name)],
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
          onFileDone: (i, outcome) async {
            if (outcome == LocalFileImportFailure.unreadable) return;
            if (outcome != null) refused++;
            await _store.markImported(folder.uri, {
              fresh[i].id: fresh[i].lastModified,
            });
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
        refused: refused,
        problem: off.problem,
      );
    }
    return WatchedFolderScanResult(added: added, refused: refused);
  }

  Future<WatchedFolderScanResult> _turnOff(
    int generation,
    WatchedFolder folder,
    WatchedFolderProblem problem,
  ) async {
    if (_stale(generation)) return const WatchedFolderScanResult();
    _generation++;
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
