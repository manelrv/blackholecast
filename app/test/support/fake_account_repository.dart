import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';

/// Account double for widget tests: no network. Each operation records its
/// call, waits for [gate] if set, throws the matching error if set, and
/// otherwise changes [state].
class FakeAccountRepository implements AccountRepository {
  FakeAccountRepository([AccountState initial = const SignedOut()])
    : _state = initial;

  AccountState _state;
  final _controller = StreamController<AccountState>.broadcast();

  Future<void>? gate;
  Object? requestCodeError;
  Object? signInError;
  Object? signOutError;
  Object? deleteError;

  /// `(email, locale)` of every code request.
  final codeRequests = <(String, String)>[];

  /// `(email, code)` of every sign-in.
  final signIns = <(String, String)>[];
  int signOuts = 0;
  int deletes = 0;

  void emit(AccountState state) {
    _state = state;
    _controller.add(state);
  }

  /// How many times [watch] was called (a retry re-reads the account).
  int watches = 0;

  /// The state the next [watch] starts from, once; null keeps the current.
  AccountState? stateOnNextWatch;

  @override
  Stream<AccountState> watch() async* {
    watches++;
    if (stateOnNextWatch case final next?) {
      _state = next;
      stateOnNextWatch = null;
    }
    yield _state;
    yield* _controller.stream;
  }

  @override
  Future<void> requestCode(String email, String locale) async {
    codeRequests.add((email, locale));
    await gate;
    if (requestCodeError case final error?) throw error;
  }

  @override
  Future<void> signIn(
    String email,
    String code, {
    SignInCancellation? cancellation,
  }) async {
    signIns.add((email, code));
    await gate;
    if (signInError case final error?) throw error;
    if (cancellation?.isCancelled ?? false) {
      throw const AccountException(AccountFailureKind.cancelled);
    }
    emit(SignedIn(email: email));
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    await gate;
    if (signOutError case final error?) throw error;
    emit(const SignedOut());
  }

  /// What [deleteAccount] reports when it works.
  DeleteAccountResult deleteResult = DeleteAccountResult.deleted;

  @override
  Future<DeleteAccountResult> deleteAccount() async {
    deletes++;
    await gate;
    if (deleteError case final error?) throw error;
    if (deleteResult != DeleteAccountResult.superseded) {
      emit(const SignedOut());
    }
    return deleteResult;
  }
}
