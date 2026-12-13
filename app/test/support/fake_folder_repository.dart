import 'dart:async';

import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [FolderRepository]: same validation, ordering and release rules
/// as the drift one, no stamps; [writes] records every change.
class FakeFolderRepository implements FolderRepository {
  FakeFolderRepository({
    Iterable<Folder> folders = const [],
    Map<String, String?> memberships = const {},
  }) {
    for (final f in folders) {
      _folders[f.id] = f;
    }
    _members.addAll(memberships);
  }

  final _folders = <String, Folder>{};
  final _members = <String, String?>{};
  final _changes = StreamController<void>.broadcast();

  /// Names of the calls that changed something, in order.
  final writes = <String>[];

  /// The folders in manual order.
  List<Folder> get current {
    final all = _folders.values.where((f) => !f.removed).toList()
      ..sort((a, b) {
        final p = a.position.compareTo(b.position);
        if (p != 0) return p;
        final n = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return n != 0 ? n : a.id.compareTo(b.id);
      });
    return List.unmodifiable(all);
  }

  /// The folder of each podcast now (only in folders that exist).
  Map<String, String> get memberships => {
    for (final e in _members.entries)
      if (e.value != null && (_folders[e.value]?.removed == false))
        e.key: e.value!,
  };

  Stream<T> _watch<T>(T Function() read) {
    late final StreamController<T> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<T>(
      onListen: () {
        controller.add(read());
        sub = _changes.stream.listen((_) => controller.add(read()));
      },
      // Not returned: a future from the root zone would never complete under
      // the test clock, so `watch(...).first` would hang.
      onCancel: () => unawaited(sub?.cancel()),
    );
    return controller.stream;
  }

  void _notify(String write) {
    writes.add(write);
    _changes.add(null);
  }

  @override
  Stream<List<Folder>> watchAll() => _watch(() => current);

  @override
  Stream<Map<String, String>> watchMemberships() => _watch(() => memberships);

  @override
  Future<Folder?> get(String id) async {
    final f = _folders[id];
    return f == null || f.removed ? null : f;
  }

  Folder _checked(Folder folder) {
    if (!folder.isValid) throw InvalidFolderException(folder.issues);
    final clean = folder.copyWith(name: folder.name.trim());
    if (!clean.isValid) throw InvalidFolderException(clean.issues);
    return clean;
  }

  @override
  Future<Folder> create({
    required String name,
    required SmartListColour colour,
    required FolderIcon icon,
  }) async {
    final id = newFolderId();
    _checked(
      Folder(id: id, name: name, colour: colour, icon: icon, position: 0),
    );
    final last = current.fold<int>(
      -1,
      (m, f) => f.position > m ? f.position : m,
    );
    final folder = _checked(
      Folder(
        id: id,
        name: name,
        colour: colour,
        icon: icon,
        position: last + 1,
      ),
    );
    _folders[id] = folder;
    _notify('create');
    return folder;
  }

  @override
  Future<void> update(Folder folder) async {
    final clean = _checked(folder);
    final old = _folders[clean.id];
    if (old == null || old.removed) return;
    final next = old.copyWith(
      name: clean.name,
      colour: clean.colour,
      icon: clean.icon,
    );
    if (next == old) return;
    _folders[clean.id] = next;
    _notify('update');
  }

  @override
  Future<void> move(String id, int delta) async {
    final order = [...current];
    final from = order.indexWhere((f) => f.id == id);
    final to = from + delta;
    if (delta == 0 || from < 0 || to < 0 || to >= order.length) return;
    order.insert(to, order.removeAt(from));
    for (final (i, f) in order.indexed) {
      _folders[f.id] = f.copyWith(position: i);
    }
    _notify('move');
  }

  @override
  Future<void> delete(String id) async {
    final f = _folders[id];
    if (f == null || f.removed) return;
    _folders[id] = f.copyWith(removed: true);
    for (final key in _members.keys.toList()) {
      if (_members[key] == id) _members[key] = null;
    }
    _notify('delete');
  }

  @override
  Future<void> setFolder(Uri feedUrl, String? folderId) async {
    final issues = <FolderIssue>{
      if (!isSyncableMembershipUrl(feedUrl.toString())) FolderIssue.feedUrl,
      if (folderId != null && !isCanonicalUuid(folderId)) FolderIssue.id,
    };
    if (issues.isNotEmpty) throw InvalidFolderException(issues);
    if (folderId != null && await get(folderId) == null) {
      throw const InvalidFolderException({FolderIssue.unknownFolder});
    }
    final key = normalizeFeedUrl(feedUrl).toString();
    if (_members[key] == folderId) return;
    _members[key] = folderId;
    _notify('setFolder');
  }
}
