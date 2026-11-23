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
/// A session is bound to the API it was issued by (`AccountApi.origin`): one
/// stored for another origin, or by a build that did not record it, reads as
/// signed out and its tokens are never sent anywhere (they stay in the
/// keychain until a sign-in replaces them or the user signs out).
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

  /// Changes with every sign-in (so every account switch), sign-out and
  /// refused refresh. Work started for one session checks it is unchanged
  /// before it writes (the sync engine, inside every write transaction).
  int get generation => _generation;
  Future<String>? _refreshing;
  Future<void> _queue = Future.value();

  AccountState get _state => switch (_session) {
    final session? => SignedIn(email: session.email),
    null when _readFailed => const AccountUnreadable(),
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
    // A session whose sign-in was cancelled but could not be deleted then is
    // not a session: delete it now, and read as signed out whatever happens.
    if (stored != null && await _isDiscarded(stored)) {
      stored = null;
    }
    // Tokens issued by another API are not this device's session.
    _session = stored != null && stored.origin == _api.origin ? stored : null;
    _loaded = true;
    final recovered = _readFailed;
    _readFailed = false;
    if (recovered) _changes.add(_state);
  });

  /// Whether [stored] is the cancelled session the store recorded. Tries to
  /// delete it (and the record) again; a failure only leaves both for the next
  /// start.
  Future<bool> _isDiscarded(StoredSession stored) async {
    String? discarded;
    try {
      discarded = await _store.readDiscarded();
    } catch (_) {
      return false;
    }
    if (discarded == null || discarded != stored.refreshToken) return false;
    try {
      await _store.clear();
      await _store.writeDiscarded(null);
    } catch (_) {}
    return true;
  }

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
  ///
  /// With [expectedGeneration] it throws `notSignedIn` unless the session is
  /// still that one (see [generation]); [forceRefresh] refreshes even when the
  /// token looks fresh (the server refused it).
  Future<String> accessToken({
    bool signOutOnRefusal = true,
    int? expectedGeneration,
    bool forceRefresh = false,
  }) async {
    await _ensureLoaded();
    if (_pending != null) {
      await _locked(_persistPending);
      if (_pending != null) {
        throw const AccountException(AccountFailureKind.unknown);
      }
    }
    // The caller works for one session: another one (a sign-in meanwhile) is
    // not theirs to use or to refresh.
    if (expectedGeneration != null && expectedGeneration != _generation) {
      throw const AccountException(AccountFailureKind.notSignedIn);
    }
    final session = _session;
    if (session == null) {
      // A keychain that could not be read is not "signed out": the caller may
      // try again later, and nothing signs the device out.
      throw AccountException(
        _readFailed
            ? AccountFailureKind.unknown
            : AccountFailureKind.notSignedIn,
      );
    }
    if (!forceRefresh &&
        session.accessExpiresAt.isAfter(_now().add(refreshMargin))) {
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

  /// A valid access token and the user it belongs to (what a sync run
  /// needs). Throws like [accessToken].
  Future<({String accessToken, String userId, int generation})>
  credentials() async {
    await _ensureLoaded();
    // The token, the user and the generation must belong to the same
    // session: capture the generation first and refuse a token that
    // resolves after a sign-in, sign-out or refusal changed it.
    final generation = _generation;
    final String token;
    try {
      token = await accessToken(expectedGeneration: generation);
    } on AccountException catch (e) {
      // A different session now (a sign-in replaced it) is a race the caller
      // can retry; no session at all is a sign-out.
      if (e.kind == AccountFailureKind.notSignedIn &&
          _generation != generation &&
          _session != null) {
        throw const AccountException(AccountFailureKind.sessionChanged);
      }
      rethrow;
    }
    final session = _session;
    if (session == null) {
      throw const AccountException(AccountFailureKind.notSignedIn);
    }
    if (_generation != generation) {
      throw const AccountException(AccountFailureKind.sessionChanged);
    }
    return (accessToken: token, userId: session.userId, generation: generation);
  }

  /// Runs [body] (a short database commit of a sync run) while no sign-in,
  /// sign-out or refusal can happen: it takes the same lock as they do. It
  /// runs only if [generation] is still the session's, else throws
  /// `notSignedIn` without running it. Never hold it across the network.
  Future<T> commit<T>(int generation, Future<T> Function() body) =>
      _locked(() async {
        if (generation != _generation) {
          throw const AccountException(AccountFailureKind.notSignedIn);
        }
        return body();
      });

  /// Stores the tokens of a successful sign-in and emits [SignedIn]; returns
  /// true. When [cancelled] says so (checked right before the write) nothing
  /// is stored and it returns false. Throws `unknown`, changing nothing, when
  /// the keychain refuses.
  Future<bool> signedIn(TokenResponse response, {bool Function()? cancelled}) =>
      _locked(() async {
        if (cancelled?.call() ?? false) return false;
        final session = _toStored(response);
        // What this sign-in replaces, to put back when it is cancelled.
        StoredSession? previous;
        try {
          previous = await _store.read();
        } catch (_) {}
        try {
          await _store.write(session);
        } catch (_) {
          throw const AccountException(AccountFailureKind.unknown);
        }
        // Cancelled while the keychain was busy: undo exactly this session
        // (not one another sign-in stored meanwhile) and publish nothing.
        if (cancelled?.call() ?? false) {
          await _undo(session, previous);
          return false;
        }
        _generation++;
        _refreshing = null;
        _pending = null;
        _loaded = true;
        _readFailed = false;
        _session = session;
        _changes.add(_state);
        return true;
      });

  /// Puts the keychain back as it was before a cancelled sign-in: first the
  /// session it replaced; if that cannot be written, the cancelled session is
  /// deleted; only when that fails too is it recorded as discarded, so the
  /// next start never reads it as signed in. A session another sign-in stored
  /// meanwhile is never touched.
  Future<void> _undo(StoredSession session, StoredSession? previous) async {
    Future<bool> stillOurs() async =>
        (await _store.read())?.refreshToken == session.refreshToken;
    if (previous != null) {
      try {
        if (!await stillOurs()) return;
        await _store.write(previous);
        return;
      } catch (_) {}
    }
    try {
      if (!await stillOurs()) return;
      await _store.clear();
      return;
    } catch (_) {}
    try {
      await _store.writeDiscarded(session.refreshToken);
    } catch (_) {}
  }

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

  /// Signs out, but only the session of [generation]: false, changing
  /// nothing, when the user signed out or in meanwhile. Takes the session
  /// lock like every other change. Throws `unknown`, staying signed in, when
  /// the keychain cannot delete the tokens.
  Future<bool> endSession(int generation) => _locked(() async {
    if (generation != _generation) return false;
    await _clear();
    return true;
  });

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

  StoredSession _toStored(TokenResponse response) => StoredSession(
    accessToken: response.accessToken,
    accessExpiresAt: response.accessExpiresAt,
    refreshToken: response.refreshToken,
    userId: response.user.id,
    email: response.user.email,
    origin: _api.origin,
  );
}
