import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/block_status.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/state/sync_controller.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_block_status_source.dart';
import '../support/fake_sync_runner.dart';

/// When sync runs: after sign-in and at start, resume, a refresh, a queued
/// change (debounced), with backoff after a failure, never when signed out
/// (T5, L16).
void main() {
  late FakeSyncRunner runner;
  late StreamController<AccountState> account;
  late bool foreground;
  late SyncController controller;
  late List<SyncStatus> statuses;
  FakeBlockStatusSource? blocks;

  const signedIn = SignedIn(email: 'ana@example.com');

  var wall = DateTime(2026, 1, 1, 12);
  var mono = Duration.zero;

  void build(FakeAsync async, {AccountState? initial}) {
    wall = DateTime(2026, 1, 1, 12);
    mono = Duration.zero;
    runner = FakeSyncRunner();
    account = StreamController<AccountState>.broadcast(sync: true);
    foreground = true;
    controller = SyncController(
      runner: runner,
      account: account.stream,
      isForeground: () => foreground,
      blockStatus: blocks,
      now: () => wall,
      monotonic: () => mono,
    );
    statuses = [];
    controller.statuses.listen(statuses.add);
    controller.start();
    if (initial != null) account.add(initial);
    async.flushMicrotasks();
  }

  setUp(() => blocks = null);

  void run(void Function(FakeAsync async) body) {
    fakeAsync((async) {
      build(async);
      body(async);
      controller.dispose();
      async.flushMicrotasks();
    });
  }

  group('account state', () {
    test('signed in at start syncs at once', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 1);
        expect(controller.status.syncing, isFalse);
        expect(controller.status.lastSyncedAt, runner.synced);
        expect(controller.status.failure, isNull);
      });
    });

    test('status is syncing while the run is in flight', () {
      run((async) {
        runner.gate = Completer<void>();
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.syncing, isTrue);
        runner.gate!.complete();
        async.flushMicrotasks();
        expect(controller.status.syncing, isFalse);
        expect(statuses.map((s) => s.syncing), [true, false]);
      });
    });

    test('signing in later syncs at once', () {
      run((async) {
        account.add(const SignedOut());
        async.flushMicrotasks();
        expect(runner.runs, 0);
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 1);
      });
    });

    test('signed out resets the sync state and does not sync', () {
      run((async) {
        account.add(const SignedOut());
        async.flushMicrotasks();
        expect(runner.resets, 1);
        expect(runner.runs, 0);
        expect(controller.status, const SyncStatus());
      });
    });

    test('signing out forgets the last sync time and pending timers', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        runner.pending.add(null);
        account.add(const SignedOut());
        async.flushMicrotasks();
        expect(controller.status, const SyncStatus());
        async.elapse(const Duration(minutes: 1));
        expect(runner.runs, 1);
        expect(runner.resets, 1);
      });
    });

    test('a sign-out during a run resets after the run ends', () {
      run((async) {
        runner.gate = Completer<void>();
        account.add(signedIn);
        async.flushMicrotasks();
        account.add(const SignedOut());
        async.flushMicrotasks();
        expect(runner.resets, 0);
        runner.gate!.complete();
        async.flushMicrotasks();
        expect(runner.calls, ['run', 'reset']);
        expect(controller.status, const SyncStatus());
      });
    });

    test('an unreadable keychain neither syncs nor resets', () {
      run((async) {
        account.add(const AccountUnreadable());
        async.flushMicrotasks();
        expect(runner.runs, 0);
        expect(runner.resets, 0);
      });
    });

    test('an unreadable keychain after sign-in keeps the state', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        account.add(const AccountUnreadable());
        async.flushMicrotasks();
        expect(runner.resets, 0);
        expect(controller.status.lastSyncedAt, isNotNull);
      });
    });

    test('the same state twice syncs once', () {
      run((async) {
        account.add(signedIn);
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 1);
      });
    });
  });

  group('triggers', () {
    test('resume and refresh sync when signed in', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        controller.requestSync();
        async.flushMicrotasks();
        expect(runner.runs, 2);
      });
    });

    test('they do nothing when signed out', () {
      run((async) {
        account.add(const SignedOut());
        controller.requestSync();
        async.flushMicrotasks();
        expect(runner.runs, 0);
      });
    });

    test('a request during a run joins it', () {
      run((async) {
        runner.gate = Completer<void>();
        account.add(signedIn);
        async.flushMicrotasks();
        controller.requestSync();
        controller.requestSync();
        runner.gate!.complete();
        async.flushMicrotasks();
        expect(runner.runs, 1);
      });
    });

    test('a queued change syncs after 5 seconds of quiet', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        runner.pending.add(null);
        async.elapse(const Duration(seconds: 4, milliseconds: 900));
        expect(runner.runs, 1);
        async.elapse(const Duration(milliseconds: 200));
        expect(runner.runs, 2);
      });
    });

    test('more changes restart the wait', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        for (var i = 0; i < 3; i++) {
          runner.pending.add(null);
          async.elapse(const Duration(seconds: 4));
        }
        expect(runner.runs, 1);
        async.elapse(const Duration(seconds: 1));
        expect(runner.runs, 2);
      });
    });

    test('the cap fires at 30 seconds after the first change', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        runner.pending.add(null);
        for (var i = 0; i < 14; i++) {
          async.elapse(const Duration(seconds: 2));
          runner.pending.add(null);
        }
        expect(runner.runs, 1, reason: '28 s in');
        async.elapse(const Duration(seconds: 2, milliseconds: 100));
        expect(runner.runs, 2);
      });
    });

    test('a change during a run syncs again after it', () {
      run((async) {
        runner.gate = Completer<void>();
        account.add(signedIn);
        async.flushMicrotasks();
        runner.pending.add(null);
        async.elapse(const Duration(seconds: 6));
        expect(runner.runs, 1);
        runner.gate!.complete();
        async.flushMicrotasks();
        runner.gate = null;
        async.elapse(const Duration(seconds: 1));
        expect(runner.runs, 2);
      });
    });

    test('changes are ignored when signed out', () {
      run((async) {
        account.add(const SignedOut());
        async.flushMicrotasks();
        runner.pending.add(null);
        async.elapse(const Duration(minutes: 1));
        expect(runner.runs, 0);
      });
    });
  });

  group('failures', () {
    test(
      'a network failure is shown and retried after 30 s, 2 min, 10 min',
      () {
        run((async) {
          runner.failures.addAll(
            List.filled(5, const SyncException(SyncFailureKind.network)),
          );
          account.add(signedIn);
          async.flushMicrotasks();
          expect(controller.status.failure, SyncFailureKind.network);
          expect(controller.status.syncing, isFalse);
          async.elapse(const Duration(seconds: 29));
          expect(runner.runs, 1);
          async.elapse(const Duration(seconds: 1));
          expect(runner.runs, 2);
          async.elapse(const Duration(minutes: 1, seconds: 59));
          expect(runner.runs, 2);
          async.elapse(const Duration(seconds: 1));
          expect(runner.runs, 3);
          async.elapse(const Duration(minutes: 9, seconds: 59));
          expect(runner.runs, 3);
          async.elapse(const Duration(seconds: 1));
          expect(runner.runs, 4);
          // The cap: every 10 minutes after that.
          async.elapse(const Duration(minutes: 10));
          expect(runner.runs, 5);
          async.elapse(const Duration(minutes: 10));
          expect(runner.runs, 6);
          expect(controller.status.failure, isNull, reason: 'the 6th worked');
        });
      },
    );

    test('a success resets the backoff', () {
      run((async) {
        runner.failures.addAll(const [
          SyncException(SyncFailureKind.server),
          SyncException(SyncFailureKind.server),
        ]);
        account.add(signedIn);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 30));
        async.elapse(const Duration(minutes: 2));
        expect(runner.runs, 3);
        expect(controller.status.failure, isNull);
        runner.failures.add(const SyncException(SyncFailureKind.network));
        controller.requestSync();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 30));
        expect(runner.runs, 5, reason: 'back to the first step');
      });
    });

    test('the last sync time stays through a failure', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        final last = controller.status.lastSyncedAt;
        runner.failures.add(const SyncException(SyncFailureKind.network));
        controller.requestSync();
        async.flushMicrotasks();
        expect(controller.status.lastSyncedAt, last);
        expect(controller.status.failure, SyncFailureKind.network);
      });
    });

    test('no retry while the app is in the background', () {
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        foreground = false;
        async.elapse(const Duration(minutes: 5));
        expect(runner.runs, 1);
      });
    });

    test('the next trigger after the background still syncs', () {
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        foreground = false;
        async.elapse(const Duration(minutes: 5));
        foreground = true;
        controller.requestSync();
        async.flushMicrotasks();
        expect(runner.runs, 2);
        expect(controller.status.failure, isNull);
      });
    });

    for (final kind in [
      SyncFailureKind.unauthorized,
      SyncFailureKind.notSignedIn,
      SyncFailureKind.unavailable,
      SyncFailureKind.invalidRequest,
    ]) {
      test('${kind.name} is shown and not retried by itself', () {
        run((async) {
          runner.failures.add(SyncException(kind));
          account.add(signedIn);
          async.flushMicrotasks();
          expect(controller.status.failure, kind);
          async.elapse(const Duration(hours: 1));
          expect(runner.runs, 1);
        });
      });
    }

    test('an unexpected error counts as unknown and is retried', () {
      run((async) {
        runner.onRun = () => throw StateError('boom');
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.failure, SyncFailureKind.unknown);
        runner.onRun = null;
        async.elapse(const Duration(seconds: 30));
        expect(runner.runs, 2);
      });
    });

    test('signing out cancels a pending retry', () {
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        account.add(const SignedOut());
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 5));
        expect(runner.runs, 1);
      });
    });
  });

  group('Sync now', () {
    test('runs now, also after a failure, and completes when done', () {
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.unauthorized));
        account.add(signedIn);
        async.flushMicrotasks();
        var done = false;
        controller.syncNow().then((_) => done = true);
        async.flushMicrotasks();
        expect(runner.runs, 2);
        expect(done, isTrue);
        expect(controller.status.failure, isNull);
      });
    });

    test('does not throw when the run fails', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        runner.failures.add(const SyncException(SyncFailureKind.network));
        Object? error;
        controller.syncNow().then<void>(
          (_) {},
          onError: (Object e) {
            error = e;
          },
        );
        async.flushMicrotasks();
        expect(error, isNull);
        expect(controller.status.failure, SyncFailureKind.network);
      });
    });

    test('while signed out it does nothing', () {
      run((async) {
        account.add(const SignedOut());
        controller.syncNow();
        async.flushMicrotasks();
        expect(runner.runs, 0);
      });
    });
  });

  group('the foreground gate (D15)', () {
    test('a queued change in the background starts no run; resume runs it', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 1);
        foreground = false;
        runner.pending.add(null);
        async.elapse(const Duration(minutes: 2));
        expect(runner.runs, 1, reason: 'background audio saves progress');
        foreground = true;
        controller.requestSync();
        async.flushMicrotasks();
        expect(runner.runs, 2);
      });
    });

    test('a steady stream of changes in the background starts no run', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        foreground = false;
        for (var i = 0; i < 20; i++) {
          runner.pending.add(null);
          async.elapse(const Duration(seconds: 6));
        }
        expect(runner.runs, 1);
      });
    });

    test('a sign-in while in the background waits for resume', () {
      run((async) {
        foreground = false;
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 0);
        foreground = true;
        controller.requestSync();
        async.flushMicrotasks();
        expect(runner.runs, 1);
      });
    });

    test('a request in the background does nothing', () {
      run((async) {
        account.add(signedIn);
        async.flushMicrotasks();
        foreground = false;
        controller.requestSync();
        unawaited(controller.syncNow());
        async.flushMicrotasks();
        expect(runner.runs, 1);
      });
    });

    test('the run that follows a change does not start in the background', () {
      run((async) {
        runner.gate = Completer<void>();
        account.add(signedIn);
        async.flushMicrotasks();
        runner.pending.add(null);
        async.elapse(const Duration(seconds: 6));
        foreground = false;
        runner.gate!.complete();
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 1));
        expect(runner.runs, 1);
      });
    });
  });

  group('dispose', () {
    test('cancels timers and stops listening', () {
      fakeAsync((async) {
        build(async);
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        runner.pending.add(null);
        controller.dispose();
        async.elapse(const Duration(minutes: 20));
        expect(runner.runs, 1);
        account.add(const SignedOut());
        async.flushMicrotasks();
        expect(runner.resets, 0);
      });
    });
  });

  group('rate limit and a session that changed (review follow-ups A1, A3)', () {
    test('waits at least the Retry-After, not the backoff', () {
      run((async) {
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(minutes: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 1);
        async.elapse(const Duration(minutes: 4, seconds: 59));
        expect(runner.runs, 1);
        async.elapse(const Duration(seconds: 2));
        expect(runner.runs, 2);
        expect(controller.status.failure, isNull);
        expect(controller.status.retryAt, isNull);
      });
    });

    test('the wait follows monotonic time, not the wall clock', () {
      run((async) {
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(minutes: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 1);

        // The device clock jumps a day ahead: the wait is not shortened.
        wall = wall.add(const Duration(days: 1));
        mono = const Duration(minutes: 1);
        unawaited(controller.syncNow());
        async.flushMicrotasks();
        expect(runner.runs, 1);

        // The clock goes a day back: the wait is not extended.
        wall = wall.subtract(const Duration(days: 2));
        mono = const Duration(minutes: 5, seconds: 1);
        unawaited(controller.syncNow());
        async.flushMicrotasks();
        expect(runner.runs, 2);
      });
    });

    test('a shorter Retry-After keeps the backoff step', () {
      run((async) {
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(seconds: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 29));
        expect(runner.runs, 1);
        async.elapse(const Duration(seconds: 2));
        expect(runner.runs, 2);
      });
    });

    test('the status shows the wait', () {
      run((async) {
        final start = wall;
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(minutes: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.failure, SyncFailureKind.rateLimited);
        final wait = controller.status.retryAt!.difference(start);
        expect(wait, greaterThanOrEqualTo(const Duration(minutes: 5)));
        expect(wait, lessThan(const Duration(minutes: 5, seconds: 1)));
      });
    });

    test('Sync now during the wait runs nothing and keeps showing it', () {
      run((async) {
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(minutes: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        final shown = controller.status;
        unawaited(controller.syncNow());
        async.flushMicrotasks();
        expect(runner.runs, 1);
        expect(controller.status, shown);
        // The retry timer survived: the run after the wait still happens.
        async.elapse(const Duration(minutes: 5, seconds: 1));
        expect(runner.runs, 2);
      });
    });

    test('no automatic trigger runs during the wait', () {
      run((async) {
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(minutes: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        controller.requestSync();
        runner.pending.add(null);
        async.elapse(const Duration(minutes: 1));
        expect(runner.runs, 1);
        async.elapse(const Duration(minutes: 4, seconds: 1));
        expect(runner.runs, 2);
      });
    });

    test('signing out and in again does not inherit the wait', () {
      run((async) {
        runner.failures.add(
          const SyncException(
            SyncFailureKind.rateLimited,
            retryAfter: Duration(minutes: 5),
          ),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        account.add(const SignedOut());
        async.flushMicrotasks();
        expect(controller.status, const SyncStatus());
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 2);
      });
    });

    test('a session that changed is retried once at once', () {
      run((async) {
        runner.failures.add(
          const SyncException(SyncFailureKind.sessionChanged),
        );
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 2);
        expect(controller.status.failure, isNull);
        expect(controller.status.lastSyncedAt, runner.synced);
      });
    });

    test('a second session change is reported and retried later', () {
      run((async) {
        runner.failures.addAll(const [
          SyncException(SyncFailureKind.sessionChanged),
          SyncException(SyncFailureKind.sessionChanged),
        ]);
        account.add(signedIn);
        async.flushMicrotasks();
        expect(runner.runs, 2);
        expect(controller.status.failure, SyncFailureKind.sessionChanged);
        async.elapse(const Duration(seconds: 31));
        expect(runner.runs, 3);
        expect(controller.status.failure, isNull);
      });
    });
  });

  group('block status (S2.2 of laliga-block-notice)', () {
    test('a network failure during a block says so, with the ISPs', () {
      blocks = FakeBlockStatusSource(const BlockNotice(['Movistar', 'DIGI']));
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.failure, SyncFailureKind.network);
        expect(controller.status.block?.isps, ['Movistar', 'DIGI']);
        expect(blocks!.asked, 1);
      });
    });

    test('no block: the plain network failure', () {
      blocks = FakeBlockStatusSource();
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.failure, SyncFailureKind.network);
        expect(controller.status.block, isNull);
        expect(blocks!.asked, 1);
      });
    });

    test('other failures never ask for the status', () {
      blocks = FakeBlockStatusSource(const BlockNotice([]));
      run((async) {
        runner.failures.addAll(const [
          SyncException(SyncFailureKind.server),
          SyncException(SyncFailureKind.unauthorized),
        ]);
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.block, isNull);
        async.elapse(const Duration(seconds: 31));
        expect(controller.status.block, isNull);
        expect(blocks!.asked, 0);
      });
    });

    test('the next successful sync clears the notice', () {
      blocks = FakeBlockStatusSource(const BlockNotice(['DIGI']));
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.block, isNotNull);
        async.elapse(const Duration(seconds: 30));
        expect(controller.status.failure, isNull);
        expect(controller.status.block, isNull);
      });
    });

    test('the retry after a block that ended shows the plain failure', () {
      blocks = FakeBlockStatusSource(const BlockNotice(['DIGI']));
      run((async) {
        runner.failures.addAll(const [
          SyncException(SyncFailureKind.network),
          SyncException(SyncFailureKind.network),
        ]);
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.block, isNotNull);
        blocks!.notice = null;
        async.elapse(const Duration(seconds: 30));
        expect(controller.status.failure, SyncFailureKind.network);
        expect(controller.status.block, isNull);
      });
    });

    test('a failing source is no block and does not break the retry', () {
      run((async) {
        runner.failures.add(const SyncException(SyncFailureKind.network));
        account.add(signedIn);
        async.flushMicrotasks();
        expect(controller.status.failure, SyncFailureKind.network);
        async.elapse(const Duration(seconds: 30));
        expect(controller.status.failure, isNull);
      });
    });
  });

  group(
    'the failure log and the last attempt (S2, S3 of sync-failure-diagnostics)',
    () {
      late List<String> printed;
      late DebugPrintCallback previous;

      setUp(() {
        printed = [];
        previous = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) =>
            printed.add(message ?? '');
      });
      tearDown(() => debugPrint = previous);

      List<String> syncLines() =>
          printed.where((l) => l.startsWith('sync:')).toList();

      test('a network failure logs the kind only', () {
        run((async) {
          runner.failures.add(const SyncException(SyncFailureKind.network));
          account.add(signedIn);
          async.flushMicrotasks();
          expect(syncLines(), ['sync: failed (network)']);
        });
      });

      test('a failure with a status logs it, and nothing else', () {
        run((async) {
          runner.failures.add(
            const SyncException(SyncFailureKind.server, statusCode: 503),
          );
          account.add(signedIn);
          async.flushMicrotasks();
          expect(syncLines(), ['sync: failed (server) http 503']);
          expect(printed.join(), isNot(contains('ana@example.com')));
          expect(printed.join(), isNot(contains('http:')));
          expect(printed.join(), isNot(contains('https:')));
        });
      });

      test('a rate limit logs 429', () {
        run((async) {
          runner.failures.add(
            const SyncException(
              SyncFailureKind.rateLimited,
              retryAfter: Duration(seconds: 5),
              statusCode: 429,
            ),
          );
          account.add(signedIn);
          async.flushMicrotasks();
          expect(syncLines(), ['sync: failed (rateLimited) http 429']);
        });
      });

      test(
        'one line per failed run: the repeat after sessionChanged is one run',
        () {
          run((async) {
            runner.failures.addAll(const [
              SyncException(SyncFailureKind.sessionChanged),
              SyncException(SyncFailureKind.network),
            ]);
            account.add(signedIn);
            async.flushMicrotasks();
            expect(runner.runs, 2);
            expect(syncLines(), ['sync: failed (network)']);
          });
        },
      );

      test('a later failed run logs again, a success logs nothing', () {
        run((async) {
          runner.failures.addAll(const [
            SyncException(SyncFailureKind.network),
            SyncException(SyncFailureKind.network),
          ]);
          account.add(signedIn);
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 30));
          expect(syncLines(), hasLength(2));
          async.elapse(const Duration(minutes: 2));
          expect(controller.status.failure, isNull);
          expect(syncLines(), hasLength(2));
        });
      });

      test('the status keeps the HTTP status and the time of the attempt', () {
        run((async) {
          runner.failures.add(
            const SyncException(SyncFailureKind.server, statusCode: 500),
          );
          account.add(signedIn);
          async.flushMicrotasks();
          expect(controller.status.failureStatusCode, 500);
          expect(controller.status.failedAt, wall);
          async.elapse(const Duration(seconds: 30));
          expect(controller.status.failure, isNull);
          expect(controller.status.failureStatusCode, isNull);
          expect(controller.status.failedAt, isNull);
        });
      });
    },
  );
}
