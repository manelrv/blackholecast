import 'dart:async';

import '../../domain/account_repository.dart';
import '../../domain/account_token_store.dart';
import '../api/generated/exports.dart';
import 'account_api.dart';

/// The tokens of this device and the sign-in state they imply.
///
/// [accessToken] is what callers that talk to the server for the signed-in
/// user (the sync client, later) use: it refreshes the pair when the access
/// token is expired or within [refreshMargin] of expiring, and concurrent
/// callers share one refresh. A refresh the server refuses as
/// `invalid_refresh_token` signs the device out (tokens deleted); a network
/// or other failure keeps the tokens and the state, so a spell offline never
/// signs anyone out.
///
/// Every change of the stored session runs in one queue, and each sign-in,
/// sign-out and refusal starts a new *generation*. A refresh remembers the
/// generation it started in: when it completes after the session changed (a
/// sign-out while its request was in flight), its result is discarded without
/// touching the keychain and its caller gets `notSignedIn`.
class AuthSession {
  AuthSession({
    required this._api,
    required this._store,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// A token that expires sooner than this is refreshed before use.
  static const refreshMargin = Duration(seconds: 60);

  final AccountApi _api;
  final AccountTokenStore _store;
  final DateTime Function() _now;
  final _changes = StreamController<AccountState>.broadcast();

  /// The session as stored.
  StoredSession? _session;

  /// A pair received from a refresh that the keychain refused to store. The
  /// server already rotated to it, so it is the only usable pair: it is
  /// written before anything else happens and never handed out until it was.
  StoredSession? _pending;
  bool _loaded = false;
  bool _readFailed = false;
  int _generation = 0;
  Future<String>? _refreshing;
  Future<void> _queue = Future.value();

  AccountState get _state => switch (_session) {
    final session? => SignedIn(email: session.email),
    null => const SignedOut(),
  };

  /// Runs [op] after every earlier queued operation, whatever their outcome.
  Future<T> _locked<T>(Future<T> Function() op) {
    final result = _queue.then((_) => op());
    _queue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// Reads the keychain once. A keychain failure deletes nothing and is not
  /// remembered as "no session": the next call reads again, and when that
  /// finds a session the watchers are told.
  Future<void> _ensureLoaded() => _locked(() async {
    if (_loaded) return;
    StoredSession? stored;
    var readable = true;
    try {
      stored = await _store.read();
    } catch (_) {
      readable = false;
    }
    if (!readable) {
      _readFailed = true;
      return;
    }
    _session = stored;
    _loaded = true;
    if (_readFailed && stored != null) _changes.add(_state);
    _readFailed = false;
  });

  /// The current state, then every change.
  Stream<AccountState> watch() => Stream.multi((controller) {
    var changed = false;
    final subscription = _changes.stream.listen((state) {
      changed = true;
      controller.add(state);
    });
    controller.onCancel = subscription.cancel;
    _ensureLoaded().then((_) {
      if (!changed) controller.add(_state);
    });
  });

  /// A valid access token, refreshed first when needed. Throws
  /// [AccountException]: `notSignedIn` when there is no session (or the
  /// refresh token was refused, or the session changed meanwhile), `network`
  /// and the like when the refresh could not be done, `unknown` when a
  /// received pair could not be stored yet (the next call retries the write).
  ///
  /// With [signOutOnRefusal] false a refused refresh token still throws
  /// `notSignedIn` but deletes nothing: for callers (account deletion) that
  /// must not give up the tokens before the server confirmed.
  Future<String> accessToken({bool signOutOnRefusal = true}) async {
    await _ensureLoaded();
    if (_pending != null) {
      await _locked(_persistPending);
      if (_pending != null) {
        throw const AccountException(AccountFailureKind.unknown);
      }
    }
    final session = _session;
    if (session == null) {
      throw const AccountException(AccountFailureKind.notSignedIn);
    }
    if (session.accessExpiresAt.isAfter(_now().add(refreshMargin))) {
      return session.accessToken;
    }
    final generation = _generation;
    final refresh = _refreshing ??= _startRefresh(session, generation);
    String? token;
    AccountException? failure;
    try {
      token = await refresh;
    } on AccountException catch (e) {
      failure = e;
    }
    if (failure == null) return token!;
    if (generation != _generation) {
      throw const AccountException(AccountFailureKind.notSignedIn);
    }
    if (failure.kind == AccountFailureKind.notSignedIn && signOutOnRefusal) {
      await _locked(() => _clearIfCurrent(generation));
    }
    throw failure;
  }

  Future<String> _startRefresh(StoredSession old, int generation) {
    late final Future<String> refresh;
    refresh = _refresh(old, generation).whenComplete(() {
      if (identical(_refreshing, refresh)) _refreshing = null;
    });
    return refresh;
  }

  Future<String> _refresh(StoredSession old, int generation) async {
    final response = await _api.refresh(
      RefreshRequest(refreshToken: old.refreshToken),
    );
    return _locked(() async {
      if (generation != _generation) {
        throw const AccountException(AccountFailureKind.notSignedIn);
      }
      _pending = _toStored(response);
      await _persistPending();
      if (_pending != null) {
        throw const AccountException(AccountFailureKind.unknown);
      }
      return _session!.accessToken;
    });
  }

  /// Writes the pending pair; it stays pending when the keychain refuses.
  Future<void> _persistPending() async {
    final next = _pending;
    if (next == null) return;
    var written = true;
    try {
      await _store.write(next);
    } catch (_) {
      written = false;
    }
    if (!written) return;
    _session = next;
    _pending = null;
    _loaded = true;
  }

  /// Stores the tokens of a successful sign-in and emits [SignedIn]. Throws
  /// `unknown`, changing nothing, when the keychain refuses.
  Future<void> signedIn(TokenResponse response) => _locked(() async {
    final session = _toStored(response);
    try {
      await _store.write(session);
    } catch (_) {
      throw const AccountException(AccountFailureKind.unknown);
    }
    _generation++;
    _refreshing = null;
    _pending = null;
    _loaded = true;
    _session = session;
    _changes.add(_state);
  });

  /// The access token as it is, expired or not; null when there is none. For
  /// the best-effort logout, which must not refresh.
  Future<String?> currentAccessToken() async {
    await _ensureLoaded();
    return (_pending ?? _session)?.accessToken;
  }

  /// Deletes the tokens and emits [SignedOut], also when the keychain could
  /// not be read before. A refresh still in flight is discarded. Throws
  /// `unknown`, staying signed in, when the keychain cannot delete them.
  Future<void> signOutLocally() {
    _generation++;
    _refreshing = null;
    return _locked(_clear);
  }

  Future<void> _clearIfCurrent(int generation) async {
    if (generation == _generation) await _clear();
  }

  Future<void> _clear() async {
    try {
      await _store.clear();
    } catch (_) {
      throw const AccountException(AccountFailureKind.unknown);
    }
    _generation++;
    _refreshing = null;
    _pending = null;
    _loaded = true;
    _readFailed = false;
    final wasSignedIn = _session != null;
    _session = null;
    if (wasSignedIn) _changes.add(const SignedOut());
  }

  static StoredSession _toStored(TokenResponse response) => StoredSession(
    accessToken: response.accessToken,
    accessExpiresAt: response.accessExpiresAt,
    refreshToken: response.refreshToken,
    userId: response.user.id,
    email: response.user.email,
  );
}
