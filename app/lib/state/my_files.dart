import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart' show userAgent;
import '../data/feed/feed_fetcher.dart' show FeedFetcher;
import '../data/local_files/import_folder_store.dart';
import '../data/local_files/ivoox_lookup.dart';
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

  /// Records whether the screen [who] is on screen.
  void set(Object who, {required bool visible}) =>
      visible ? _visible.add(who) : _visible.remove(who);

  void remove(Object who) => _visible.remove(who);
}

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

  /// The files of the batch that is being copied, each with what to call when
  /// it is finished: files that arrive meanwhile (a second drop) join it
  /// instead of being lost.
  List<(PickedAudio, void Function(PickedAudio)?)>? _batch;

  /// Copies [files]. [onSettled] is called once for each file when nothing
  /// more will read it: added, refused or failed (also for files that joined
  /// a batch already running).
  Future<void> importFiles(
    List<PickedAudio> files, {
    void Function(PickedAudio file)? onSettled,
  }) async {
    if (files.isEmpty) return;
    final running = _batch;
    final items = [for (final f in files) (f, onSettled)];
    if (running != null) {
      running.addAll(items);
      state = MyFilesImportState(
        total: running.length,
        done: state.done,
        current: state.current,
        added: state.added,
        errors: state.errors,
      );
      return;
    }
    final batch = _batch = items;
    _hideDone?.cancel();
    final library = ref.read(localFileLibraryProvider);
    final errors = <MyFilesImportError>[];
    var added = 0;
    String? lastFolder;
    for (var i = 0; i < batch.length; i++) {
      final (file, settled) = batch[i];
      state = MyFilesImportState(
        total: batch.length,
        done: i,
        current: file.name,
        added: added,
        errors: errors,
      );
      final path = file.path;
      try {
        if (path == null) {
          throw const LocalFileImportException(
            LocalFileImportFailure.unreadable,
            'no path',
          );
        }
        await library.import(path, originalName: file.name);
        added++;
        lastFolder = File(path).parent.path;
      } on LocalFileImportException catch (e) {
        errors.add(MyFilesImportError(name: file.name, failure: e.failure));
      } on Object {
        errors.add(
          MyFilesImportError(
            name: file.name,
            failure: LocalFileImportFailure.unreadable,
          ),
        );
      } finally {
        settled?.call(file);
      }
    }
    _batch = null;
    state = MyFilesImportState(
      total: batch.length,
      done: batch.length,
      added: added,
      errors: List.unmodifiable(errors),
    );
    if (lastFolder != null) {
      await ref.read(importFolderStoreProvider).write(lastFolder);
    }
    if (errors.isEmpty) _hideDone = Timer(doneVisible, dismiss);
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
