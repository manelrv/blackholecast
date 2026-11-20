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

  @override
  Stream<AccountState> watch() async* {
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
  Future<void> signIn(String email, String code) async {
    signIns.add((email, code));
    await gate;
    if (signInError case final error?) throw error;
    emit(SignedIn(email: email));
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    await gate;
    if (signOutError case final error?) throw error;
    emit(const SignedOut());
  }

  @override
  Future<void> deleteAccount() async {
    deletes++;
    await gate;
    if (deleteError case final error?) throw error;
    emit(const SignedOut());
  }
}
