import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart' show userAgent;
import '../data/feed/feed_fetcher.dart' show FeedFetcher;
import '../data/local_files/import_folder_store.dart';
import '../data/local_files/ivoox_lookup.dart';
import '../data/local_files/incoming_audio_guard.dart';
import '../data/local_files/my_files_view_store.dart';
import '../data/local_files/system_local_file_picker.dart';
import '../domain/episode_player.dart' show EpisodePlayer;
import '../domain/local_file_picker.dart';
import '../domain/local_files.dart';
import '../domain/my_files_view.dart';
import 'providers.dart';

/// Where the My files order, grouping and open groups are kept: the device's
/// settings table.
final myFilesViewStoreProvider = Provider<MyFilesViewStore>(
  (ref) => SettingsMyFilesViewStore(ref.watch(databaseProvider)),
);

/// Where the folder of the last file added is kept: the device's settings
/// table.
final importFolderStoreProvider = Provider<ImportFolderStore>(
  (ref) => SettingsImportFolderStore(ref.watch(databaseProvider)),
);

/// The lookup of a file's iVoox id on iVoox (S16), over the app's HTTP client
/// and user agent. Only a tap on "Look up on iVoox" calls it.
final ivooxLookupProvider = Provider<IvooxLookup>(
  (ref) => IvooxLookup(
    pages: ref.watch(feedPageFinderProvider),
    // Its own fetcher, limited to iVoox's feed host (https, redirects too):
    // the app's shared one keeps its usual policy.
    feeds: FeedFetcher(
      client: ref.watch(httpClientProvider),
      userAgent: userAgent,
      httpsHosts: IvooxLookup.feedHosts,
    ),
  ),
);

/// How the My files list is ordered and grouped, and which groups are open:
/// kept on the device (never synced).
final myFilesViewProvider =
    AsyncNotifierProvider<MyFilesViewNotifier, MyFilesView>(
      MyFilesViewNotifier.new,
    );

class MyFilesViewNotifier extends AsyncNotifier<MyFilesView> {
  @override
  Future<MyFilesView> build() => ref.watch(myFilesViewStoreProvider).read();

  Future<void> _set(MyFilesView view) async {
    state = AsyncData(view);
    await ref.read(myFilesViewStoreProvider).write(view);
  }

  MyFilesView get _current => state.value ?? const MyFilesView();

  Future<void> setSort(LocalFileSort sort) =>
      _set(_current.copyWith(sort: sort));

  Future<void> setGroup(LocalFileGroupBy group) =>
      _set(_current.copyWith(group: group));

  /// Opens or closes the group [key] of the grouping mode [mode].
  Future<void> setExpanded(LocalFileGroupBy mode, String key, bool open) {
    final keys = {...?_current.expanded[mode]};
    open ? keys.add(key) : keys.remove(key);
    return _set(
      _current.copyWith(expanded: {..._current.expanded, mode: keys}),
    );
  }

  /// Forgets the open groups that are not in [present] (the keys of the groups
  /// that exist now, per grouping mode): a group that comes back later starts
  /// collapsed. One write, and none when nothing is forgotten.
  Future<void> retainGroups(Map<LocalFileGroupBy, Set<String>> present) {
    final expanded = {
      for (final e in _current.expanded.entries)
        e.key: e.value.intersection(present[e.key] ?? const <String>{}),
    };
    final same = _current.expanded.entries.every(
      (e) => expanded[e.key]!.length == e.value.length,
    );
    return same ? Future.value() : _set(_current.copyWith(expanded: expanded));
  }
}

/// Whether files are being dragged over the window now (the drop zone of My
/// files lights up).
final myFilesDropHoverProvider = NotifierProvider<MyFilesDropHover, bool>(
  MyFilesDropHover.new,
);

class MyFilesDropHover extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool over) => state = over;
}

/// Whether a My files screen is on screen now (the Library tab is the
/// selected one and it is that tab's top route), not merely built: a tab that
/// is not selected keeps its screens built. A plain object (nothing listens),
/// kept by the screens themselves.
final myFilesPresenceProvider = Provider<MyFilesPresence>(
  (ref) => MyFilesPresence(),
);

class MyFilesPresence {
  final _visible = <Object>{};

  bool get visible => _visible.isNotEmpty;

  /// True from a request to open My files until the screen has reported itself
  /// on screen: another arrival in between must not open a second one.
  bool opening = false;

  /// Records whether the screen [who] is on screen.
  void set(Object who, {required bool visible}) =>
      visible ? _visible.add(who) : _visible.remove(who);

  void remove(Object who) => _visible.remove(who);
}

/// The rule for trusting the scratch paths native sends.
final incomingAudioGuardProvider = Provider<IncomingAudioGuard>(
  (ref) => IncomingAudioGuard.system(),
);

/// The system picker for audio files.
final localFilePickerProvider = Provider<LocalFilePicker>(
  (ref) => SystemLocalFilePicker(defaultTargetPlatform),
);

/// A file that was not added.
class MyFilesImportError {
  const MyFilesImportError({required this.name, required this.failure});

  final String name;
  final LocalFileImportFailure failure;

  /// The extension of [name], lower case, without the dot; null when it has
  /// none.
  String? get extension {
    final dot = name.lastIndexOf('.');
    return dot <= 0 || dot == name.length - 1
        ? null
        : name.substring(dot + 1).toLowerCase();
  }
}

/// What the import of a batch of files is doing.
class MyFilesImportState {
  const MyFilesImportState({
    this.total = 0,
    this.done = 0,
    this.current,
    this.added = 0,
    this.errors = const [],
  });

  /// Files in the batch being copied (0 when idle).
  final int total;

  /// Files finished (added or refused).
  final int done;

  /// The name of the file being copied now.
  final String? current;

  /// Files added so far in this batch (kept after it ends, until [errors] or
  /// the next batch are dismissed).
  final int added;

  /// Files refused in this batch, until dismissed.
  final List<MyFilesImportError> errors;

  bool get running => current != null;
}

/// Copies the files the user chose, one after the other, and keeps the
/// progress and the refusals for the screen. Lives as long as the app, so
/// leaving the screen does not lose the feedback.
final myFilesImportProvider =
    NotifierProvider<MyFilesImportController, MyFilesImportState>(
      MyFilesImportController.new,
    );

class MyFilesImportController extends Notifier<MyFilesImportState> {
  /// How long "N files added" stays when nothing was refused. A refusal stays
  /// until it is dismissed.
  static const doneVisible = Duration(seconds: 4);

  Timer? _hideDone;

  /// Counts the batches; a done-notice timer only dismisses its own.
  var _batchSeq = 0;

  @override
  MyFilesImportState build() {
    ref.onDispose(() => _hideDone?.cancel());
    return const MyFilesImportState();
  }

  /// Asks the system picker for files and imports them.
  Future<void> pickAndImport() async {
    if (state.running) return;
    final picked = await ref
        .read(localFilePickerProvider)
        .pick(
          localFileExtensions,
          initialDirectory: await ref.read(importFolderStoreProvider).read(),
        );
    await importFiles(picked);
  }

  /// The batch being copied, while one runs; files that arrive meanwhile (a
  /// share of several files reaches the app one by one, a second drop) join it.
  List<_ImportItem>? _batch;

  /// Copies [files], one after the other, with progress and refusals in the
  /// state. With [temporary] the paths are scratch copies native made (an
  /// incoming file, see `blackholecast/opml_open`): each one is checked
  /// against the private cache folder ([IncomingAudioGuard]: a regular file
  /// inside it, links resolved) before it is read, and deleted once imported
  /// or refused; its folder is not remembered. A path that fails the check is
  /// refused as unreadable and neither read nor deleted. With [stage] a file is
  /// made available only when its turn comes (the watched folder copies one
  /// document at a time): it gives the path of the scratch copy of
  /// `files[index]`, handled as [temporary]; it may throw [ImportSkipped] to
  /// drop the file without a refusal, or a [LocalFileImportException] for the
  /// refusal to show. [isCurrent] is asked of each of these files after every wait and
  /// just before its import: when it says false the caller gave up (its watch was stopped or
  /// replaced) and the file is dropped without a refusal, its scratch copy
  /// deleted. [inTransaction] runs in the transaction that stores the row of
  /// each file that is added (see `LocalFileLibrary.import`). [onFileDone] runs after each file, once its row is
  /// stored (or it was refused), before the next one starts. [onSettled] (a
  /// drop's security-scoped grant, T6) is called once for each file when
  /// nothing more will read it: added, refused, skipped or failed, also for
  /// files that joined a batch already running.
  ///
  /// The refusals of earlier batches stay in the state until dismissed: a later
  /// batch adds to them.
  ///
  /// Returns what happened to each of [files], in order: null when it was
  /// added, otherwise why it was not. Returns an empty list when [files] is
  /// empty, and when a batch is already running: then [files] join that batch,
  /// except with [stage], which does nothing (the caller tries again later).
  Future<List<LocalFileImportFailure?>> importFiles(
    List<PickedAudio> files, {
    bool temporary = false,
    Future<String> Function(int index)? stage,
    Future<void> Function(int index, LocalFileImportFailure? outcome)?
    onFileDone,
    bool Function()? isCurrent,
    Future<void> Function(int index)? inTransaction,
    void Function(PickedAudio file)? onSettled,
  }) async {
    if (files.isEmpty) return const [];
    final items = [
      for (final (i, file) in files.indexed)
        _ImportItem(
          file,
          temporary: temporary || stage != null,
          stage: stage == null ? null : () => stage(i),
          onDone: onFileDone == null
              ? null
              : (outcome) => onFileDone(i, outcome),
          inTransaction: inTransaction == null ? null : () => inTransaction(i),
          isCurrent: isCurrent,
          onSettled: onSettled,
        ),
    ];
    final running = _batch;
    if (running != null) {
      // A caller that wants the outcome of its files (the watched folder,
      // with [stage]) is not queued: it would remember files it never saw.
      if (stage == null) {
        running.addAll(items);
        state = MyFilesImportState(
          total: running.length,
          done: state.done,
          current: state.current,
          added: state.added,
          errors: state.errors,
        );
      }
      return const [];
    }
    _hideDone?.cancel();
    final seq = ++_batchSeq;
    final batch = _batch = [...items];
    final library = ref.read(localFileLibraryProvider);
    final guard = ref.read(incomingAudioGuardProvider);
    final errors = <MyFilesImportError>[...state.errors];
    final outcomes = <LocalFileImportFailure?>[];
    var added = 0;
    String? lastFolder;
    for (var i = 0; i < batch.length; i++) {
      final item = batch[i];
      final file = item.file;
      state = MyFilesImportState(
        total: batch.length,
        done: i,
        current: file.name,
        added: added,
        errors: List.unmodifiable(errors),
      );
      String? path = file.path;
      LocalFileImportFailure? outcome;
      var shown = true;
      try {
        if (file.refusal != null) {
          throw LocalFileImportException(file.refusal!);
        }
        if (!item.isCurrent()) throw const ImportSkipped();
        if (item.stage != null) path = await item.stage!();
        if (path == null) {
          throw const LocalFileImportException(
            LocalFileImportFailure.unreadable,
            'no path',
          );
        }
        if (item.temporary) {
          path = await guard.verify(path);
          if (path == null) {
            throw const LocalFileImportException(
              LocalFileImportFailure.unreadable,
              'not a private scratch file',
            );
          }
        }
        if (!item.isCurrent()) throw const ImportSkipped();
        await library.import(
          path,
          originalName: file.name,
          inTransaction: item.inTransaction,
          // Asked again when the library lets this import in: a delete step
          // may have held it while the watch was stopped.
          admit: item.isCurrent,
        );
        added++;
        if (!item.temporary) lastFolder = File(path).parent.path;
      } on ImportSkipped {
        outcome = LocalFileImportFailure.unreadable;
        shown = false;
      } on LocalFileImportNotAdmitted {
        outcome = LocalFileImportFailure.unreadable;
        shown = false;
      } on LocalFileImportException catch (e) {
        outcome = e.failure;
      } on Object {
        outcome = LocalFileImportFailure.unreadable;
      } finally {
        try {
          if (item.temporary && path != null) await guard.delete(path);
        } finally {
          item.onSettled?.call(file);
        }
      }
      if (outcome != null && shown) {
        errors.add(MyFilesImportError(name: file.name, failure: outcome));
      }
      if (i < files.length) outcomes.add(outcome);
      try {
        await item.onDone?.call(outcome);
      } on Object {
        // Bookkeeping of the caller must not stop the batch.
      }
    }
    _batch = null;
    state = MyFilesImportState(
      total: batch.length,
      done: batch.length,
      added: added,
      errors: List.unmodifiable(errors),
    );
    // Armed before the awaited write and only for this batch: a newer batch
    // (or its refusal) is never dismissed by an older batch's timer.
    if (errors.isEmpty) {
      _hideDone = Timer(doneVisible, () {
        if (_batchSeq == seq) dismiss();
      });
    }
    if (lastFolder != null) {
      await ref.read(importFolderStoreProvider).write(lastFolder);
    }
    return outcomes;
  }

  /// Clears the result of the last batch.
  void dismiss() {
    _hideDone?.cancel();
    state = const MyFilesImportState();
  }
}

/// Deletes the file [id] of My files. When it is the one loaded in [player],
/// it is unloaded first (the mini player no longer shows it and nothing keeps
/// playing from a copy that is about to go); a position the player still
/// reports afterwards is dropped by the state repository (a deleted file gets
/// no state row back). The one delete path of the UI: the menu today, auto-delete (T9) later.
Future<void> deleteLocalFile({
  required LocalFileLibrary library,
  required EpisodePlayer player,
  required String id,
}) async {
  final loaded = player.state;
  if (isLocalFeedUrl(loaded.podcast?.feedUrl) && loaded.episode?.guid == id) {
    await player.unload();
  }
  await library.delete(id);
}

class _ImportItem {
  _ImportItem(
    this.file, {
    required this.temporary,
    this.stage,
    this.onDone,
    this.inTransaction,
    this.onSettled,
    bool Function()? isCurrent,
  }) : isCurrent = isCurrent ?? _always;

  static bool _always() => true;

  final PickedAudio file;
  final bool temporary;
  final Future<String> Function()? stage;
  final Future<void> Function(LocalFileImportFailure? outcome)? onDone;
  final Future<void> Function()? inTransaction;

  /// Called once when nothing more will read the file (T6 drops).
  final void Function(PickedAudio file)? onSettled;

  /// Whether whoever asked for this file still wants it. Belongs to the item,
  /// not to the batch: files that join a running batch from another source
  /// (a share, the picker) carry none and are never dropped for a watch that
  /// was stopped.
  final bool Function() isCurrent;
}

/// Thrown by a `stage` function to drop a file without showing a refusal (the
/// caller gave up on it: its watch was stopped or replaced).
class ImportSkipped implements Exception {
  const ImportSkipped();
}
