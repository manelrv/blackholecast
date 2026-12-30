import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _Read {
  _Read(this.table);

  final String table;
  final entered = Completer<void>();
  final release = Completer<void>();
  final error = StateError('read failed');
  late final stack = StackTrace.fromString('original $table stack');
  bool fails = false;

  void finish() {
    if (!release.isCompleted) release.complete();
  }
}

class _Reads extends QueryInterceptor {
  final states = _Read('episode_states');
  final archive = _Read('episode_archive');

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    for (final read in [states, archive]) {
      if (!sql.contains('FROM "${read.table}"')) continue;
      read.entered.complete();
      await read.release.future;
      if (read.fails) Error.throwWithStackTrace(read.error, read.stack);
    }
    return super.runSelect(executor, sql, args);
  }
}

void main() {
  const wait = Duration(seconds: 5);
  for (final (statesFails, archiveFails, archiveFirst) in [
    (true, false, false),
    (false, true, true),
    (true, true, false),
    (true, true, true),
  ]) {
    test(
      'watchAll: states=$statesFails archive=$archiveFails archiveFirst=$archiveFirst',
      () async {
        final uncaught = <Object>[];
        final done = Completer<void>();
        runZonedGuarded(() async {
          try {
            final reads = _Reads();
            reads.states.fails = statesFails;
            reads.archive.fails = archiveFails;
            final db = AppDatabase(
              NativeDatabase.memory().interceptWith(reads),
            );
            final errors = <(Object, StackTrace)>[];
            final reported = Completer<void>();
            final sub = DriftEpisodeStateRepository(db).watchAll().listen(
              (_) =>
                  reported.completeError(StateError('unexpected stream value')),
              onError: (Object error, StackTrace stack) {
                errors.add((error, stack));
                if (!reported.isCompleted) reported.complete();
              },
            );
            try {
              // Neither query is allowed to finish before both enter.
              await Future.wait([
                reads.states.entered.future,
                reads.archive.entered.future,
              ]).timeout(wait);
              if (archiveFirst) {
                reads.archive.finish();
                await pumpEventQueue();
                expect(errors, isEmpty, reason: 'states take precedence');
              }
              reads.states.finish();
              // The state failure must not wait for the other read.
              await reported.future.timeout(wait);
              reads.archive.finish();
              await pumpEventQueue();
              final expected = statesFails ? reads.states : reads.archive;
              expect(errors, hasLength(1));
              expect(errors.single.$1, same(expected.error));
              expect(errors.single.$2.toString(), expected.stack.toString());
            } finally {
              reads.states.finish();
              reads.archive.finish();
              await sub.cancel();
              await db.close();
            }
            done.complete();
          } catch (error, stack) {
            done.completeError(error, stack);
          }
        }, (error, _) => uncaught.add(error));
        await done.future.timeout(const Duration(seconds: 12));
        expect(uncaught, isEmpty);
      },
    );
  }
}
