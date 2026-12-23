import 'package:blackholecast/domain/recent_errors.dart';

/// In-memory [RecentErrorStore]: keeps what was recorded, newest first.
class FakeRecentErrorStore implements RecentErrorStore {
  FakeRecentErrorStore({DateTime Function()? now})
    : _now = now ?? (() => DateTime.utc(2026, 12, 23, 10, 0));

  final DateTime Function() _now;
  final entries = <RecentError>[];

  @override
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  }) async => entries.add(
    RecentError(time: _now(), source: source, kind: kind, code: code),
  );

  @override
  Future<List<RecentError>> recent() async => entries.reversed.toList();

  /// "source kind code" of each entry, oldest first.
  List<String> get lines => [
    for (final e in entries)
      '${e.source.name} ${e.kind}${e.code == null ? '' : ' ${e.code}'}',
  ];
}
