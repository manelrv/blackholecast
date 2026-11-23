import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../domain/sync.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../account/account_messages.dart';
import '../account/sign_in_screen.dart';

/// The Account section at the top of Settings (S16–S20): sign in (optional),
/// then the email, Sign out and Delete account.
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

  /// "Synced 5 minutes ago": the age of the last run, to the minute, hour or
  /// day. A time ahead of the clock reads as just now.
  String _syncText(AppLocalizations l10n, SyncStatus status) {
    if (status.syncing) return l10n.accountSyncing;
    final until = status.retryAt;
    if (status.failure != null && until != null) {
      final wait = until.difference(ref.read(accountClockProvider)());
      if (wait > Duration.zero) {
        return l10n.accountSyncRateLimitedIn(accountWaitText(l10n, wait));
      }
    }
    if (status.failure case final failure?) {
      // "Will retry" only when the controller will.
      return SyncException(failure).retryable
          ? l10n.accountSyncFailed
          : l10n.accountSyncFailedNoRetry;
    }
    final last = status.lastSyncedAt;
    if (last == null) return l10n.accountSyncNever;
    final age = ref.read(accountClockProvider)().difference(last);
    if (age.inMinutes < 1) return l10n.accountSyncedJustNow;
    if (age.inHours < 1) return l10n.accountSyncedMinutesAgo(age.inMinutes);
    if (age.inDays < 1) return l10n.accountSyncedHoursAgo(age.inHours);
    return l10n.accountSyncedDaysAgo(age.inDays);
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
              title: Text(_syncText(l10n, sync)),
              subtitle:
                  sync.queuePartial && !sync.syncing && sync.failure == null
                  ? Text(l10n.accountSyncPartial)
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
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            l10n.settingsAccount,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        body,
      ],
    );
  }
}
