import 'package:drift/drift.dart';

/// A stream that emits when one of [tables] changes, for a watcher that
/// re-reads with its own queries afterwards.
///
/// Drift shares one stream between `customSelect` watchers with the same SQL
/// and arguments and invalidates it by the tables of the first one only. Two
/// watchers on different tables that both run `SELECT 1` therefore miss each
/// other's changes. Name the watcher ([owner], an identifier unique to its
/// caller) so its SQL is its own; never write a bare `SELECT 1` for this.
extension ChangeWatch on GeneratedDatabase {
  Stream<List<QueryRow>> watchChanges(
    String owner,
    Set<ResultSetImplementation<dynamic, dynamic>> tables,
  ) => customSelect('SELECT 1 AS $owner', readsFrom: tables).watch();
}
