import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import 'account_messages.dart';
import '../widgets/bhc_app_bar.dart';

/// Opens the sign-in flow: email, then the code. Completes with true once
/// signed in.
Future<bool> openSignIn(BuildContext context) async {
  final signedIn = await Navigator.of(context)
      .push<bool>(MaterialPageRoute(builder: (_) => const SignInScreen()));
  return signedIn ?? false;
}

/// The message of a failed code request. When the server is unreachable the
/// block status says whether a LaLiga block is the cause (it never throws).
Future<String> _requestCodeError(
  WidgetRef ref,
  AppLocalizations l10n,
  AccountException e,
) async {
  if (e.kind == AccountFailureKind.network) {
    final block = await ref.read(blockStatusSourceProvider).current();
    if (block != null) return accountBlockedMessage(l10n, block);
  }
  return accountErrorMessage(l10n, e);
}

/// Step 1: the email the code is sent to.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  String? _error;
  bool _busy = false;

  /// The same loose check the repository makes; the server is the real judge.
  static final _plain = RegExp(r'^[^\s@]+@[^\s@.]+(\.[^\s@.]+)+$');

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context);
    final email = _email.text.trim();
    if (!_plain.hasMatch(email)) {
      setState(() => _error = l10n.accountEmailInvalid);
      return;
    }
    final locale = accountEmailLocale(
      Localizations.localeOf(context).languageCode,
    );
    final repository = ref.read(accountRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await repository.requestCode(email, locale);
    } on AccountException catch (e) {
      error = await _requestCodeError(ref, l10n, e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error != null) return;
    final signedIn = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CodeScreen(email: email.toLowerCase())),
    );
    if (signedIn == true && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: BhcAppBar(title: Text(l10n.accountSignIn)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.accountEmailExplain),
            const SizedBox(height: 16),
            TextField(
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                labelText: l10n.accountEmailLabel,
                errorText: _error,
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _send,
              child: Text(l10n.accountSendCode),
            ),
          ],
        ),
      ),
    );
  }
}

/// Step 2: the 6-digit code from the email.
class CodeScreen extends ConsumerStatefulWidget {
  const CodeScreen({super.key, required this.email});

  final String email;

  @override
  ConsumerState<CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends ConsumerState<CodeScreen> {
  final _code = TextEditingController();

  /// Cancelled when this screen goes away (Back, "Use a different email"):
  /// a sign-in still in flight then saves nothing.
  final _cancellation = SignInCancellation();
  String? _error;
  bool _busy = false;
  bool _resent = false;

  /// Seconds until Resend code works again; 0 when it does.
  int _wait = 0;
  DateTime? _deadline;
  Timer? _timer;

  @override
  void dispose() {
    _cancellation.cancel();
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _startCountdown(Duration wait) {
    _timer?.cancel();
    final now = ref.read(accountClockProvider);
    _deadline = now().add(
      wait.inSeconds < 1 ? const Duration(seconds: 1) : wait,
    );
    _wait = _remaining(now());
    // The timer only refreshes the display: the remaining time always comes
    // from the deadline, so a suspended app does not stretch the wait.
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _wait = _remaining(ref.read(accountClockProvider)()));
      if (_wait <= 0) timer.cancel();
    });
  }

  int _remaining(DateTime now) {
    final ms = _deadline!.difference(now).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  Future<void> _signIn() async {
    final l10n = AppLocalizations.of(context);
    final code = _code.text;
    if (code.length != 6) {
      setState(() => _error = l10n.accountCodeInvalid);
      return;
    }
    final repository = ref.read(accountRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
      _resent = false;
    });
    String? error;
    try {
      await repository.signIn(widget.email, code, cancellation: _cancellation);
    } on AccountException catch (e) {
      error = accountErrorMessage(l10n, e);
    }
    // Called off meanwhile (the pop started): nothing to show or navigate.
    if (!mounted || _cancellation.isCancelled) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _resend() async {
    final l10n = AppLocalizations.of(context);
    final locale = accountEmailLocale(
      Localizations.localeOf(context).languageCode,
    );
    final repository = ref.read(accountRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
      _resent = false;
    });
    String? error;
    Duration? wait;
    try {
      await repository.requestCode(widget.email, locale);
    } on AccountException catch (e) {
      if (e.kind == AccountFailureKind.rateLimited) wait = e.retryAfter;
      // With a known wait the countdown on the button says it.
      if (wait == null) error = await _requestCodeError(ref, l10n, e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _resent = error == null && wait == null;
      if (wait != null) _startCountdown(wait);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final resendLabel = _wait <= 0
        ? l10n.accountResendCode
        : _wait >= 120
        ? l10n.accountResendCountdownMinutes((_wait / 60).ceil())
        : l10n.accountResendCountdown(_wait);
    // The sign-in is called off the moment the pop starts (Back, the
    // different-email link), not when the screen is later disposed: an answer
    // that arrives during the pop animation must not store a session.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancellation.cancel();
      },
      child: Scaffold(
        appBar: BhcAppBar(title: Text(l10n.accountSignIn)),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.accountCodeSentTo(widget.email)),
              const SizedBox(height: 16),
              TextField(
                controller: _code,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                onSubmitted: (_) => _signIn(),
                decoration: InputDecoration(
                  labelText: l10n.accountCodeLabel,
                  errorText: _error,
                  errorMaxLines: 3,
                ),
              ),
              if (_resent)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.accountCodeResent),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _signIn,
                child: Text(l10n.accountSignIn),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy || _wait > 0 ? null : _resend,
                child: Text(resendLabel, textAlign: TextAlign.center),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: Text(
                  l10n.accountUseDifferentEmail,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
