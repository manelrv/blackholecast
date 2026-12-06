import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../domain/sync.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../account/account_messages.dart';
import '../account/sign_in_screen.dart';
import '../account/block_why_button.dart';
import '../account/sync_text.dart';
import 'report_problem_tile.dart';

/// The account details (S16–S20, S10): sign in (optional), then the email, the
/// sync status, Sync now, Sign out and Delete account. Shown by the account
/// screen.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  bool _busy = false;

  /// Redraws "Synced 5 minutes ago" while the screen stays open.
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _showError(AccountException error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(accountErrorMessage(AppLocalizations.of(context), error)),
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    AccountException? failure;
    try {
      await action();
    } on AccountException catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (failure != null) _showError(failure);
  }

  Future<void> _signOut() =>
      _run(() => ref.read(accountRepositoryProvider).signOut());

  Future<void> _delete() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.accountDeleteTitle),
        content: Text(l10n.accountDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.accountDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    String? message;
    try {
      message = switch (await ref
          .read(accountRepositoryProvider)
          .deleteAccount()) {
        DeleteAccountResult.deleted => l10n.accountDeleted,
        DeleteAccountResult.sessionEnded => l10n.accountSessionEnded,
        DeleteAccountResult.superseded => null,
      };
    } on AccountException catch (e) {
      // No connection or a server error: whether it was deleted is unknown.
      message =
          e.kind == AccountFailureKind.network ||
              e.kind == AccountFailureKind.unknown
          ? l10n.accountDeleteUnconfirmed
          : accountErrorMessage(l10n, e);
    }
    if (mounted) setState(() => _busy = false);
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// The partial-queue note, or the reason of a failure and the time of the
  /// last attempt (nothing under the LaLiga block notice).
  Widget? _syncSubtitle(
    BuildContext context,
    AppLocalizations l10n,
    SyncStatus sync,
  ) {
    if (sync.queuePartial && !sync.syncing && sync.failure == null) {
      return Text(l10n.accountSyncPartial);
    }
    final details = syncFailureDetails(
      l10n,
      sync,
      ref.read(accountClockProvider)(),
      Localizations.localeOf(context).toString(),
    );
    if (details == null) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(details.reason),
        if (details.attempt.isNotEmpty) Text(details.attempt),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final available = ref.watch(accountsAvailableProvider);
    final state = ref.watch(accountStateProvider).value;
    final sync =
        ref.watch(syncStatusProvider).value ??
        ref.read(syncControllerProvider).status;
    final Widget body;
    if (!available) {
      body = ListTile(title: Text(l10n.accountUnavailable));
    } else {
      body = switch (state) {
        null => const SizedBox.shrink(),
        SignedOut() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.accountSignInPrompt),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => openSignIn(context),
                child: Text(l10n.accountSignIn),
              ),
            ],
          ),
        ),
        AccountUnreadable() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.accountUnreadable),
              const SizedBox(height: 12),
              // A new read of the keychain: the provider is rebuilt.
              OutlinedButton(
                onPressed: () => ref.invalidate(accountStateProvider),
                child: Text(l10n.accountUnreadableRetry),
              ),
            ],
          ),
        ),
        SignedIn(:final email) => Column(
          children: [
            ListTile(title: Text(l10n.accountSignedInAs(email))),
            ListTile(
              leading: const Icon(Icons.sync),
              title: Text(
                syncStatusText(l10n, sync, ref.read(accountClockProvider)()),
              ),
              subtitle: _syncSubtitle(context, l10n, sync),
              trailing:
                  sync.block != null && sync.failure == SyncFailureKind.network
                  ? const BlockWhyButton()
                  : null,
            ),
            ListTile(
              leading: const Icon(Icons.sync_alt),
              title: Text(l10n.accountSyncNow),
              enabled: !sync.syncing,
              onTap: sync.syncing
                  ? null
                  : () => unawaited(ref.read(syncControllerProvider).syncNow()),
            ),
            if (sync.failure != null && !sync.syncing)
              ReportProblemTile(key: ValueKey('account-report-problem')),
            ListTile(
              leading: const Icon(Icons.logout),
              title: Text(l10n.accountSignOut),
              enabled: !_busy,
              onTap: _signOut,
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: theme.colorScheme.error,
              ),
              title: Text(
                l10n.accountDelete,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              enabled: !_busy,
              onTap: _delete,
            ),
          ],
        ),
      };
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [body],
    );
  }
}
