import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../domain/recent_errors.dart';
import '../app_storage.dart';

/// [RecentErrorStore] in one JSON file in the app data folder (S16): the last
/// [maxRecentErrors] entries younger than [recentErrorsMaxAge], pruned on
/// every write and every read.
///
/// Only the main isolate may write it: writes are serialized inside this
/// object, and two objects (or isolates) on the same file would lose entries.
/// A missing, unreadable or corrupt file counts as empty and is replaced by
/// the next write; nothing here throws.
///
/// [directory] and [now] replace the platform folder and the clock in tests.
class FileRecentErrorStore implements RecentErrorStore {
  FileRecentErrorStore({
    Future<Directory> Function()? directory,
    DateTime Function()? now,
  }) : _directory = directory ?? appDataDirectory,
       _now = now ?? DateTime.now;

  static const fileName = 'recent_errors.json';

  final Future<Directory> Function() _directory;
  final DateTime Function() _now;
  Future<void> _queue = Future.value();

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
    final at = _now().toUtc();
    final entries = await _load(at);
    entries.add(
      RecentError(
        time: at,
        source: source,
        kind: sanitizeErrorKind(kind),
        code: sanitizeErrorCode(code),
      ),
    );
    final kept = _prune(entries, at);
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode([
        for (final e in kept)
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
  }, null);

  @override
  Future<List<RecentError>> recent() => _serial(() async {
    final entries = _prune(await _load(_now().toUtc()), _now().toUtc());
    return entries.reversed.toList();
  }, const <RecentError>[]);

  Future<File> _file() async => File('${(await _directory()).path}/$fileName');

  /// The stored entries, oldest first; empty when the file is unusable.
  Future<List<RecentError>> _load(DateTime now) async {
    try {
      final file = await _file();
      if (!await file.exists()) return [];
      final data = jsonDecode(await file.readAsString());
      if (data is! List) return [];
      final entries = <RecentError>[];
      for (final item in data) {
        final entry = _parse(item);
        if (entry != null) entries.add(entry);
      }
      return entries;
    } catch (_) {
      return [];
    }
  }

  RecentError? _parse(Object? item) {
    if (item is! Map) return null;
    final t = item['t'];
    final s = item['s'];
    final k = item['k'];
    final c = item['c'];
    if (t is! String || s is! String || k is! String) return null;
    final time = DateTime.tryParse(t);
    final source = ErrorSource.values.where((v) => v.name == s).firstOrNull;
    if (time == null || source == null) return null;
    return RecentError(
      time: time.toUtc(),
      source: source,
      kind: sanitizeErrorKind(k),
      code: c is String ? sanitizeErrorCode(c) : null,
    );
  }

  /// Oldest first in, oldest first out: drops what is too old, then keeps the
  /// newest [maxRecentErrors].
  List<RecentError> _prune(List<RecentError> entries, DateTime now) {
    final fresh = [
      for (final e in entries)
        if (now.difference(e.time) < recentErrorsMaxAge) e,
    ]..sort((a, b) => a.time.compareTo(b.time));
    return fresh.length > maxRecentErrors
        ? fresh.sublist(fresh.length - maxRecentErrors)
        : fresh;
  }
}
