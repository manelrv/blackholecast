import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local_files/my_files_view_store.dart';
import '../data/local_files/system_local_file_picker.dart';
import '../domain/local_file_picker.dart';
import '../domain/local_files.dart';
import '../domain/my_files_view.dart';
import 'providers.dart';

/// Where the My files order, grouping and open groups are kept: the device's
/// settings table.
final myFilesViewStoreProvider = Provider<MyFilesViewStore>(
  (ref) => SettingsMyFilesViewStore(ref.watch(databaseProvider)),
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

  /// Forgets the open groups of [mode] that are not in [present]: a group that
  /// comes back later starts collapsed again.
  Future<void> retainGroups(LocalFileGroupBy mode, Set<String> present) {
    final keys = _current.expanded[mode];
    if (keys == null || keys.every(present.contains)) return Future.value();
    return _set(
      _current.copyWith(
        expanded: {..._current.expanded, mode: keys.intersection(present)},
      ),
    );
  }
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
  @override
  MyFilesImportState build() => const MyFilesImportState();

  /// Asks the system picker for files and imports them.
  Future<void> pickAndImport() async {
    if (state.running) return;
    final picked = await ref
        .read(localFilePickerProvider)
        .pick(localFileExtensions);
    await importFiles(picked);
  }

  Future<void> importFiles(List<PickedAudio> files) async {
    if (files.isEmpty || state.running) return;
    final library = ref.read(localFileLibraryProvider);
    final errors = <MyFilesImportError>[];
    var added = 0;
    for (final (i, file) in files.indexed) {
      state = MyFilesImportState(
        total: files.length,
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
      } on LocalFileImportException catch (e) {
        errors.add(MyFilesImportError(name: file.name, failure: e.failure));
      } on Object {
        errors.add(
          MyFilesImportError(
            name: file.name,
            failure: LocalFileImportFailure.unreadable,
          ),
        );
      }
    }
    state = MyFilesImportState(
      total: files.length,
      done: files.length,
      added: added,
      errors: List.unmodifiable(errors),
    );
  }

  /// Clears the result of the last batch.
  void dismiss() => state = const MyFilesImportState();
}
