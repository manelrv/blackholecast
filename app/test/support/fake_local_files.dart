import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:blackholecast/data/local_files/import_folder_store.dart';
import 'package:blackholecast/data/local_files/my_files_view_store.dart';
import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:blackholecast/domain/my_files_auto_delete_service.dart';
import 'package:blackholecast/domain/my_files_view.dart';

/// In-memory [LocalFileLibrary] for widget tests. [import] refuses what the
/// real one refuses by name (an extension outside [localFileExtensions]) and
/// otherwise adds a file titled by the name without its extension.
class FakeLocalFileLibrary implements LocalFileLibrary {
  FakeLocalFileLibrary([Iterable<LocalFile> files = const []])
    : _files = [...files];

  final List<LocalFile> _files;
  final _changes = StreamController<void>.broadcast();
  final imported = <String>[];
  final deleted = <String>[];

  /// How many times the completion from followed podcasts (S15) was asked.
  var completions = 0;

  /// Fails every import of a name in here as unreadable.
  final unreadable = <String>{};

  /// Refuses every import of a name in here as not audio.
  final unsupportedNames = <String>{};

  /// When set, imports wait for it (to look at the progress).
  Completer<void>? hold;

  var _next = 0;

  List<LocalFile> get _sorted =>
      [..._files]..sort((a, b) => b.addedAt.compareTo(a.addedAt));

  void _notify() => _changes.add(null);

  @override
  Stream<List<LocalFile>> watchAll() async* {
    yield _sorted;
    await for (final _ in _changes.stream) {
      yield _sorted;
    }
  }

  @override
  Stream<int> watchTotalBytes() async* {
    int total() => _files.fold(0, (sum, f) => sum + f.sizeBytes);
    yield total();
    await for (final _ in _changes.stream) {
      yield total();
    }
  }

  @override
  Future<LocalFile?> get(String id) async =>
      _files.where((f) => f.id == id).firstOrNull;

  @override
  Future<LocalFile> import(
    String sourcePath, {
    String? originalName,
    Future<void> Function()? inTransaction,
    bool Function()? admit,
  }) async {
    if (admit != null && !admit()) throw const LocalFileImportNotAdmitted();
    final name = originalName ?? sourcePath.split('/').last;
    imported.add(name);
    await hold?.future;
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? null : name.substring(dot + 1).toLowerCase();
    if (unreadable.contains(name)) {
      throw const LocalFileImportException(LocalFileImportFailure.unreadable);
    }
    final mime = localFileMimeByExtension[extension];
    if (mime == null || unsupportedNames.contains(name)) {
      throw const LocalFileImportException(LocalFileImportFailure.unsupported);
    }
    // Like the real library: the caller's write is part of the same commit, and
    // when it fails nothing is added.
    try {
      await inTransaction?.call();
    } on Object {
      imported.remove(name);
      rethrow;
    }
    final file = LocalFile(
      id: 'new${_next++}',
      title: name.substring(0, dot),
      path: '/files/$name',
      originalName: name,
      sizeBytes: 1000,
      mimeType: mime,
      addedAt: DateTime.utc(2026, 12, 20, 10, _next),
    );
    _files.add(file);
    _notify();
    return file;
  }

  /// Adds [file] as if it had been imported.
  void add(LocalFile file) {
    _files.add(file);
    _notify();
  }

  @override
  Future<void> rename(String id, String? title) async {
    final text = title?.trim();
    final i = _files.indexWhere((f) => f.id == id);
    if (i < 0) return;
    final f = _files[i];
    _files[i] = LocalFile(
      id: f.id,
      title: f.title,
      renamedTitle: text == null || text.isEmpty ? null : text,
      artist: f.artist,
      album: f.album,
      duration: f.duration,
      path: f.path,
      coverPath: f.coverPath,
      coverUrl: f.coverUrl,
      titleFinal: f.titleFinal,
      originalName: f.originalName,
      sizeBytes: f.sizeBytes,
      mimeType: f.mimeType,
      addedAt: f.addedAt,
    );
    _notify();
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    _files.removeWhere((f) => f.id == id);
    _notify();
  }

  final _pins = <String, int>{};

  /// Ids [pin] refuses (a delete is in its critical section).
  final refusePin = <String>{};

  @override
  bool pin(String id) {
    if (refusePin.contains(id)) return false;
    _pins[id] = (_pins[id] ?? 0) + 1;
    return true;
  }

  @override
  void unpin(String id) {
    final left = (_pins[id] ?? 0) - 1;
    left > 0 ? _pins[id] = left : _pins.remove(id);
  }

  @override
  bool isPinned(String id) => _pins.containsKey(id);

  /// What [isImporting] answers (a real import sets it while it runs).
  var importing = false;

  @override
  bool get isImporting => importing;

  /// Files [deleteIf] must fail on, as a copy that cannot be removed.
  final failDelete = <String>{};

  @override
  Future<bool> deleteIf(
    String id,
    Future<bool> Function(LocalFile current) allowed, {
    bool Function()? stillAllowed,
  }) async {
    final file = _files.where((f) => f.id == id).firstOrNull;
    if (file == null || importing || isPinned(id)) return false;
    if (!await allowed(file)) return false;
    if (!(stillAllowed?.call() ?? true)) return false;
    if (failDelete.contains(id)) throw const FileSystemException('busy');
    await delete(id);
    return true;
  }

  @override
  Future<void> removeStrays() async {}

  @override
  Future<int> completeFromFollowed() async {
    completions++;
    return 0;
  }

  @override
  Future<bool> completeFromLookup(String id, IvooxMatch match) async {
    final i = _files.indexWhere((f) => f.id == id);
    if (i < 0) return false;
    final f = _files[i];
    final untitled = !f.titleFinal;
    _files[i] = LocalFile(
      id: f.id,
      title: untitled ? match.title : f.title,
      titleFinal: true,
      renamedTitle: f.renamedTitle,
      artist: f.artist ?? match.podcast,
      album: f.album ?? match.podcast,
      duration: f.duration,
      path: f.path,
      coverPath: f.coverPath,
      coverUrl: f.coverPath == null && f.coverUrl == null
          ? match.cover
          : f.coverUrl,
      originalName: f.originalName,
      sizeBytes: f.sizeBytes,
      mimeType: f.mimeType,
      addedAt: f.addedAt,
    );
    _notify();
    return true;
  }
}

/// A picker that answers with [next] (empty: the user cancelled) and records
/// the extensions it was asked to filter by.
class FakeLocalFilePicker implements LocalFilePicker {
  List<PickedAudio> next = const [];
  final asked = <List<String>>[];

  /// The `initialDirectory` of each ask.
  final askedFolders = <String?>[];

  @override
  Future<List<PickedAudio>> pick(
    List<String> extensions, {
    String? initialDirectory,
  }) async {
    asked.add(extensions);
    askedFolders.add(initialDirectory);
    return next;
  }
}

/// In-memory [MyFilesViewStore].
class MemoryMyFilesViewStore implements MyFilesViewStore {
  MemoryMyFilesViewStore([this.view = const MyFilesView()]);

  MyFilesView view;
  var writes = 0;

  @override
  Future<MyFilesView> read() async => view;

  @override
  Future<void> write(MyFilesView view) async {
    writes++;
    this.view = view;
  }
}

/// In-memory [ImportFolderStore].
class MemoryImportFolderStore implements ImportFolderStore {
  MemoryImportFolderStore([this.folder]);

  String? folder;

  @override
  Future<String?> read() async => folder;

  @override
  Future<void> write(String folder) async => this.folder = folder;
}

/// In-memory [AutoDeleteStore].
class MemoryAutoDeleteStore implements AutoDeleteStore {
  MemoryAutoDeleteStore({
    this._settings = const AutoDeleteSettings(),
    this._marks = const AutoDeleteMarks(),
  });

  AutoDeleteSettings _settings;
  AutoDeleteMarks _marks;
  final _settingsChanges = StreamController<AutoDeleteSettings>.broadcast();
  final _marksChanges = StreamController<AutoDeleteMarks>.broadcast();

  /// How many times the marks were written.
  var markWrites = 0;

  @override
  Stream<AutoDeleteSettings> watchSettings() async* {
    yield _settings;
    yield* _settingsChanges.stream;
  }

  @override
  Future<AutoDeleteSettings> readSettings() async => _settings;

  @override
  Future<void> writeSettings(AutoDeleteSettings settings) async {
    _settings = settings;
    _settingsChanges.add(settings);
  }

  @override
  Stream<AutoDeleteMarks> watchMarks() async* {
    yield _marks;
    yield* _marksChanges.stream;
  }

  @override
  Future<AutoDeleteMarks> readMarks() async => _marks;

  @override
  Future<void> resetMarks(Set<String> kept) async {
    _marks = AutoDeleteMarks(kept: kept);
    _marksChanges.add(_marks);
  }

  @override
  Future<void> updateMarks(
    AutoDeleteMarks Function(AutoDeleteMarks current) change,
  ) async {
    final next = change(_marks);
    if (next == _marks) return;
    markWrites++;
    _marks = next;
    _marksChanges.add(next);
  }
}
