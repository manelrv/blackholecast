/// Account sync (S18, S19): what the rest of the app knows about it.
///
/// Pure Dart: the engine lives in `data/sync/`, the triggers in
/// `state/sync_controller.dart`.
library;

import 'block_status.dart';

/// Why a sync run failed. Never carries a payload, URL, token or email.
enum SyncFailureKind {
  /// This device has no session (or lost it meanwhile).
  notSignedIn,

  /// The server refused the access token (`401`).
  unauthorized,

  /// The server did not know the cursor; the engine starts over once.
  invalidCursor,

  /// The server refused the request as malformed (a bug of the app).
  invalidRequest,

  /// The server has no database configured: it does not offer accounts.
  unavailable,

  /// No connection, a timeout or a connection error.
  network,

  /// A 5xx answer, or a `401` for the app token (a server or build
  /// configuration problem, never the user's session): try again later.
  server,

  /// `429`: the server asks for a pause ([SyncException.retryAfter]).
  rateLimited,

  /// The session changed (a sign-in, sign-out or refusal) while the run was
  /// getting its credentials: not a sign-out; the run is tried once more.
  sessionChanged,

  /// A transcript upload would take the user over the storage quota
  /// (`413 quota_exceeded`).
  quotaExceeded,

  /// A transcript is over the size limit of the server (`413
  /// payload_too_large`): it can never be uploaded.
  payloadTooLarge,

  /// The server has no such transcript blob (`404`).
  notFound,

  /// Anything else (unreadable answer, local database error).
  unknown,
}

/// A failed sync run.
class SyncException implements Exception {
  const SyncException(this.kind, {this.retryAfter, this.statusCode});

  final SyncFailureKind kind;

  /// The HTTP status of the answer that failed the run, when there was one
  /// (null for a network failure or an answer that could not be read).
  final int? statusCode;

  /// For [SyncFailureKind.rateLimited]: how long the server asked to wait.
  final Duration? retryAfter;

  /// Whether the same run can work later without the user doing anything.
  bool get retryable =>
      kind == SyncFailureKind.network ||
      kind == SyncFailureKind.server ||
      kind == SyncFailureKind.rateLimited ||
      kind == SyncFailureKind.sessionChanged ||
      kind == SyncFailureKind.unknown;

  @override
  String toString() => 'SyncException(${kind.name})';
}

/// Where sync stands, for the Account section.
class SyncStatus {
  const SyncStatus({
    this.syncing = false,
    this.lastSyncedAt,
    this.failure,
    this.queuePartial = false,
    this.retryAt,
    this.block,
    this.failureStatusCode,
    this.failedAt,
  });

  /// A run is in progress.
  final bool syncing;

  /// The last successful run (device clock), null before the first.
  final DateTime? lastSyncedAt;

  /// Why the last run failed; null after a success.
  final SyncFailureKind? failure;

  /// The last run worked but part of the queue cannot sync (entries that
  /// cannot be sent, or beyond the limits): it stays on this device.
  final bool queuePartial;

  /// While the server asked for a pause (a rate limit): the device-clock time
  /// before which no automatic run starts and "Sync now" does nothing.
  final DateTime? retryAt;

  /// With a [SyncFailureKind.network] failure: the server cannot be reached
  /// because of a known ISP block (the status file says so); null otherwise.
  final BlockNotice? block;

  /// With a failure: the HTTP status of the answer, when there was one.
  final int? failureStatusCode;

  /// With a failure: when the failed run ended (device clock); null after a
  /// success.
  final DateTime? failedAt;

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.syncing == syncing &&
      other.lastSyncedAt == lastSyncedAt &&
      other.failure == failure &&
      other.queuePartial == queuePartial &&
      other.retryAt == retryAt &&
      other.block == block &&
      other.failureStatusCode == failureStatusCode &&
      other.failedAt == failedAt;

  @override
  int get hashCode => Object.hash(
    syncing,
    lastSyncedAt,
    failure,
    queuePartial,
    retryAt,
    block,
    failureStatusCode,
    failedAt,
  );

  @override
  String toString() =>
      'SyncStatus(syncing: $syncing, last: $lastSyncedAt, failure: $failure)';
}

/// One sync run at a time against the server (`data/sync/SyncEngine`).
abstract interface class SyncRunner {
  /// Pushes the outbox, pulls and applies every remote change. Throws
  /// [SyncException]. Concurrent calls share one run.
  Future<void> run();

  /// Forgets the sync state of the signed-out account (cursor, account id,
  /// outbox, last sync time) and keeps all local data.
  Future<void> reset();

  /// Emits when a local change was queued for sync (also once for changes
  /// queued before the first listener).
  Stream<void> get pendingChanges;

  /// When the last run succeeded (device clock); null before the first.
  Future<DateTime?> lastSyncedAt();

  /// Whether some queue entries cannot sync (they stay on this device): ones
  /// the server would refuse, or beyond the queue limits.
  Future<bool> queueNotFullySynced();
}
