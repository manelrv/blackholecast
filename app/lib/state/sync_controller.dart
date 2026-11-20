import 'dart:async';

import '../domain/account_repository.dart';
import '../domain/sync.dart';

/// Decides when sync runs and what the Account section shows about it (S18).
///
/// A run starts only while the app is in the foreground (D15: whatever the
/// trigger, nothing starts in the background; the resume trigger runs what is
/// pending). It starts right after sign-in and at app start (the account stream's
/// first signed-in state), on [requestSync] (resume, after a foreground
/// refresh), on [syncNow] (the user), and after a pause following a local
/// change: [debounce] of quiet, but at most [maxWait] after the first change
/// (listening progress is saved every few seconds, so quiet never comes while
/// an episode plays). One run at a time; a change that arrives during a run
/// gets one more run after it. A failure that may pass (offline, server
/// trouble) is retried after each of [backoff] (the last one repeats) while
/// the app is in the foreground (a retry that fires in the background starts
/// nothing); the next trigger after the background syncs. Signing out cancels everything and resets the sync state once the
/// run in flight ends; an unreadable keychain changes nothing.
///
/// Sync never blocks the UI: nothing here throws.
class SyncController {
  SyncController({
    required this._runner,
    required this._account,
    required this._isForeground,
    this.debounce = const Duration(seconds: 5),
    this.maxWait = const Duration(seconds: 30),
    this.backoff = const [
      Duration(seconds: 30),
      Duration(minutes: 2),
      Duration(minutes: 10),
    ],
  });

  final Duration debounce;
  final Duration maxWait;
  final List<Duration> backoff;

  final SyncRunner _runner;
  final Stream<AccountState> _account;
  final bool Function() _isForeground;

  final _statuses = StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();

  StreamSubscription<AccountState>? _accountSub;
  StreamSubscription<void>? _pendingSub;
  Timer? _debounceTimer;
  Timer? _maxTimer;
  Timer? _retryTimer;
  Future<void>? _running;
  bool _again = false;

  /// A sign-in arrived: run again even if the run in flight failed.
  bool _freshSession = false;
  bool _started = false;
  bool _disposed = false;
  bool _signedIn = false;
  int _step = 0;

  /// The current status, then every change in [statuses].
  SyncStatus get status => _status;

  Stream<SyncStatus> get statuses => _statuses.stream;

  /// Starts listening to the account and to local changes. Once.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _accountSub = _account.listen(_onAccount);
    _pendingSub = _runner.pendingChanges.listen((_) => _onChange());
  }

  /// A run now (app resume, after a foreground refresh) unless signed out;
  /// joins the run in flight.
  void requestSync() => unawaited(_sync());

  /// The user's "Sync now": a run now (one more after the one in flight, if
  /// any). Completes when it is done; never throws, the outcome is in
  /// [status].
  Future<void> syncNow() async {
    if (!_signedIn) return;
    _retryTimer?.cancel();
    await _sync(again: true);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelTimers();
    unawaited(_accountSub?.cancel());
    unawaited(_pendingSub?.cancel());
    unawaited(_statuses.close());
  }

  void _set(SyncStatus next) {
    if (next == _status || _disposed) return;
    _status = next;
    _statuses.add(next);
  }

  void _cancelTimers() {
    _debounceTimer?.cancel();
    _maxTimer?.cancel();
    _retryTimer?.cancel();
    _debounceTimer = null;
    _maxTimer = null;
    _retryTimer = null;
  }

  void _onAccount(AccountState state) {
    switch (state) {
      case SignedIn():
        if (_signedIn) return;
        _signedIn = true;
        _freshSession = true;
        unawaited(_begin());
      case SignedOut():
        _signedIn = false;
        _again = false;
        _step = 0;
        _cancelTimers();
        _set(const SyncStatus());
        unawaited(_resetWhenIdle());
      case AccountUnreadable():
        // Not known to be signed out: keep everything as it is.
        break;
    }
  }

  Future<void> _begin() async {
    DateTime? last;
    try {
      last = await _runner.lastSyncedAt();
    } catch (_) {}
    if (_signedIn && last != null) {
      _set(SyncStatus(lastSyncedAt: last, failure: _status.failure));
    }
    // After any run still in flight for the previous session: it is fenced
    // off and writes nothing, so this one starts fresh.
    await _sync(again: true);
  }

  Future<void> _resetWhenIdle() async {
    try {
      await _running;
    } catch (_) {}
    // Signed in again while waiting: the new account's state is not ours to
    // clear.
    if (_signedIn || _disposed) return;
    try {
      await _runner.reset();
    } catch (_) {}
  }

  void _onChange() {
    if (!_signedIn || _disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, _fire);
    _maxTimer ??= Timer(maxWait, _fire);
  }

  void _fire() {
    _debounceTimer?.cancel();
    _maxTimer?.cancel();
    _debounceTimer = null;
    _maxTimer = null;
    unawaited(_sync(again: true));
  }

  /// The one place a run starts. In the background nothing starts, whatever
  /// the trigger (a debounced change, a retry, a sign-in): the app syncs while
  /// it is open (D15), and the resume trigger runs whatever is pending.
  Future<void> _sync({bool again = false}) {
    if (!_signedIn || _disposed) return Future.value();
    final running = _running;
    if (running != null) {
      if (again) _again = true;
      return running;
    }
    if (!_isForeground()) return Future.value();
    _retryTimer?.cancel();
    return _running = _loop();
  }

  Future<void> _loop() async {
    try {
      var worked = false;
      do {
        _again = false;
        _freshSession = false;
        worked = await _once();
      } while (_again &&
          (worked || _freshSession) &&
          _signedIn &&
          !_disposed &&
          _isForeground());
    } finally {
      _running = null;
    }
  }

  Future<bool> _once() async {
    _set(SyncStatus(syncing: true, lastSyncedAt: _status.lastSyncedAt));
    SyncFailureKind? failure;
    var retryable = false;
    try {
      await _runner.run();
    } on SyncException catch (e) {
      failure = e.kind;
      retryable = e.retryable;
    } catch (_) {
      failure = SyncFailureKind.unknown;
      retryable = true;
    }
    if (!_signedIn || _disposed) return false;
    if (failure == null) {
      DateTime? last;
      try {
        last = await _runner.lastSyncedAt();
      } catch (_) {}
      _step = 0;
      var partial = false;
      try {
        partial = await _runner.queueNotFullySynced();
      } catch (_) {}
      _set(
        SyncStatus(
          lastSyncedAt: last ?? _status.lastSyncedAt,
          queuePartial: partial,
        ),
      );
      return true;
    }
    _set(SyncStatus(lastSyncedAt: _status.lastSyncedAt, failure: failure));
    if (retryable) _scheduleRetry();
    return false;
  }

  void _scheduleRetry() {
    final delay = backoff[_step < backoff.length ? _step : backoff.length - 1];
    _step++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () => unawaited(_sync()));
  }
}

/// The runner of a build or state with nothing to sync (no server): runs do
/// nothing and nothing is queued.
class DisabledSyncRunner implements SyncRunner {
  const DisabledSyncRunner();

  @override
  Future<void> run() async {}

  @override
  Future<void> reset() async {}

  @override
  Stream<void> get pendingChanges => const Stream.empty();

  @override
  Future<DateTime?> lastSyncedAt() async => null;

  @override
  Future<bool> queueNotFullySynced() async => false;
}
