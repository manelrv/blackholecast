import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/recent_errors.dart';
import '../app_storage.dart';

/// [RecentErrorStore] in one JSON file (S16): the last [maxRecentErrors]
/// entries younger than [recentErrorsMaxAge], pruned on every write and every
/// read (a read that drops anything writes the pruned list back).
///
/// The file is in the application cache folder, which the OS leaves out of
/// device backups (Android Auto Backup, iCloud and iTunes); the price is that
/// the OS may clear it under storage pressure, which only means a shorter
/// list. An earlier version kept it in the application support folder, which
/// is backed up: that copy is deleted the first time this store is used
/// (best effort).
///
/// Only the main isolate may write it: writes are serialized inside this
/// object, and two objects (or isolates) on the same file would lose entries.
/// A row that does not validate (a kind outside [recentErrorKinds], a source
/// other than app or player, a code that is not a short token, a bad time) is
/// dropped, never repaired. A missing, unreadable or corrupt file counts as
/// empty and is replaced by the next write; nothing here throws.
///
/// [directory], [legacyDirectory] and [now] replace the platform folders and
/// the clock in tests.
class FileRecentErrorStore implements RecentErrorStore {
  FileRecentErrorStore({
    Future<Directory> Function()? directory,
    Future<Directory> Function()? legacyDirectory,
    DateTime Function()? now,
  }) : _directory = directory ?? getApplicationCacheDirectory,
       _legacyDirectory = legacyDirectory ?? appDataDirectory,
       _now = now ?? DateTime.now;

  static const fileName = 'recent_errors.json';

  /// How far ahead of now an entry may be dated (clock skew); beyond it the
  /// clock was set back and the entry is dropped.
  static const _futureSkew = Duration(minutes: 1);

  final Future<Directory> Function() _directory;
  final Future<Directory> Function() _legacyDirectory;
  final DateTime Function() _now;
  Future<void> _queue = Future.value();
  bool _legacyChecked = false;

  Future<T> _serial<T>(Future<T> Function() action, T onError) {
    final result = _queue
        .then((_) => action())
        .catchError((Object _) => onError);
    _queue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  }) => _serial(() async {
    await _deleteLegacyCopy();
    final at = _now().toUtc();
    final entries = (await _load()).entries;
    entries.add(
      RecentError(
        time: at,
        source: source,
        kind: recentErrorKinds.contains(kind) ? kind : otherErrorKind,
        code: code != null && isValidErrorCode(code) ? code : null,
      ),
    );
    await _write(_prune(entries, at));
  }, null);

  @override
  Future<List<RecentError>> recent() => _serial(() async {
    await _deleteLegacyCopy();
    final now = _now().toUtc();
    final loaded = await _load();
    final kept = _prune(loaded.entries, now);
    if (!loaded.clean || kept.length != loaded.entries.length) {
      await _write(kept);
    }
    return kept.reversed.toList();
  }, const <RecentError>[]);

  Future<File> _file() async => File('${(await _directory()).path}/$fileName');

  /// Atomic: a temporary file beside it, then a rename.
  Future<void> _write(List<RecentError> entries) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode([
        for (final e in entries)
          {
            't': e.time.toIso8601String(),
            's': e.source.name,
            'k': e.kind,
            if (e.code != null) 'c': e.code,
          },
      ]),
      flush: true,
    );
    await temp.rename(file.path);
  }

  /// Deletes the copy an earlier version kept in the backed-up support folder,
  /// once per object, unless that is the same folder.
  Future<void> _deleteLegacyCopy() async {
    if (_legacyChecked) return;
    _legacyChecked = true;
    try {
      final current = (await _directory()).path;
      final legacy = (await _legacyDirectory()).path;
      if (legacy == current) return;
      for (final name in [fileName, '$fileName.tmp']) {
        final old = File('$legacy/$name');
        if (await old.exists()) await old.delete();
      }
    } catch (_) {}
  }

  /// The stored entries, oldest first, and whether every byte of the file was
  /// a valid list of valid rows (`clean`); empty when the file is unusable.
  Future<({List<RecentError> entries, bool clean})> _load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return (entries: <RecentError>[], clean: true);
      final Object? data;
      try {
        data = jsonDecode(await file.readAsString());
      } on FormatException {
        return (entries: <RecentError>[], clean: false);
      }
      if (data is! List) return (entries: <RecentError>[], clean: false);
      final entries = <RecentError>[];
      var clean = true;
      for (final item in data) {
        final entry = _parse(item);
        if (entry == null) {
          clean = false;
        } else {
          entries.add(entry);
        }
      }
      return (entries: entries, clean: clean);
    } catch (_) {
      return (entries: <RecentError>[], clean: true);
    }
  }

  /// The row as an entry, or null when any field fails validation.
  RecentError? _parse(Object? item) {
    if (item is! Map) return null;
    final t = item['t'];
    final s = item['s'];
    final k = item['k'];
    final c = item['c'];
    if (t is! String || s is! String || k is! String) return null;
    if (!recentErrorKinds.contains(k)) return null;
    if (c != null && (c is! String || !isValidErrorCode(c))) return null;
    // Only the exact form this store writes: a time that parses by
    // normalization (23:60 becomes the next day) is not a time we wrote.
    final time = DateTime.tryParse(t);
    if (time == null || time.toUtc().toIso8601String() != t) return null;
    final source = ErrorSource.values.where((v) => v.name == s).firstOrNull;
    if (source == null) return null;
    return RecentError(
      time: time.toUtc(),
      source: source,
      kind: k,
      code: c as String?,
    );
  }

  /// Drops what is 7 days old or older and what is dated more than a minute
  /// ahead (the clock was set back), then keeps the newest [maxRecentErrors],
  /// oldest first.
  List<RecentError> _prune(List<RecentError> entries, DateTime now) {
    final fresh = [
      for (final e in entries)
        if (now.difference(e.time) < recentErrorsMaxAge &&
            !e.time.isAfter(now.add(_futureSkew)))
          e,
    ]..sort((a, b) => a.time.compareTo(b.time));
    return fresh.length > maxRecentErrors
        ? fresh.sublist(fresh.length - maxRecentErrors)
        : fresh;
  }
}
