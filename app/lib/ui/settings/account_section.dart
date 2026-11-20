import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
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
    await _run(() => ref.read(accountRepositoryProvider).deleteAccount());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final available = ref.watch(accountsAvailableProvider);
    final state = ref.watch(accountStateProvider).value;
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
        AccountUnreadable() => ListTile(title: Text(l10n.accountUnreadable)),
        SignedIn(:final email) => Column(
          children: [
            ListTile(title: Text(l10n.accountSignedInAs(email))),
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
