import 'dart:async';

import 'package:drift/drift.dart' show QueryExecutor, QueryInterceptor;

/// A drift [QueryInterceptor] that holds ONE statement until the test lets it
/// go, to hit the gap between two awaits deterministically: a select whose
/// SQL and arguments satisfy [match], or (with [beforeDelete]) the next
/// DELETE. [entered] completes when the statement is held; complete
/// [release] to let it run.
///
/// Use it as `NativeDatabase.memory().interceptWith(gate)`.
class SelectGate extends QueryInterceptor {
  final entered = Completer<void>();
  final release = Completer<void>();
  bool Function(String sql, List<Object?> args)? match;
  bool beforeDelete = false;

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    if (beforeDelete && !entered.isCompleted) {
      entered.complete();
      await release.future;
    }
    return super.runDelete(executor, sql, args);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    if (!entered.isCompleted && (match?.call(sql, args) ?? false)) {
      entered.complete();
      await release.future;
    }
    return super.runSelect(executor, sql, args);
  }
}
