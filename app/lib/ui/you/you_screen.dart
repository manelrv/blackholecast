import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../account/sign_in_screen.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../settings/settings_screen.dart';
import '../stats/stats_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/hairline_rule.dart';

/// The "You" tab: History, Statistics, Downloads, Settings and Account.
class YouScreen extends ConsumerWidget {
  const YouScreen({super.key});

  void _open(BuildContext context, Widget screen) =>
      Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: BhcColors.of(context).muted,
    );
    final available = ref.watch(accountsAvailableProvider);
    final account = ref.watch(accountStateProvider).value;
    final String? accountLine = !available
        ? l10n.accountUnavailable
        : switch (account) {
            SignedIn(:final email) => l10n.accountSignedInAs(email),
            SignedOut() => l10n.accountSignInPrompt,
            AccountUnreadable() => l10n.accountUnreadable,
            null => null,
          };
    // Signed out: the entry goes straight to sign-in; otherwise to Settings,
    // where the account section lives.
    final signIn = available && account is SignedOut;

    Widget entry(
      IconData icon,
      String title,
      VoidCallback onTap, {
      String? subtitle,
    }) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitleTextStyle: muted,
      onTap: onTap,
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BhcSpacing.edge,
                16,
                BhcSpacing.edge,
                12,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.navYou,
                  key: const ValueKey('you-title'),
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ),
            const HairlineRule(indent: BhcSpacing.edge),
            entry(
              Icons.history,
              l10n.historyTitle,
              () => _open(context, const HistoryScreen()),
            ),
            entry(
              Icons.bar_chart,
              l10n.statsTitle,
              () => _open(context, const StatsScreen()),
            ),
            entry(
              Icons.download,
              l10n.downloadsTitle,
              () => _open(context, const DownloadsScreen()),
            ),
            const HairlineRule(indent: BhcSpacing.edge),
            entry(
              Icons.person_outline,
              l10n.settingsAccount,
              () => signIn
                  ? openSignIn(context)
                  : _open(context, const SettingsScreen()),
              subtitle: accountLine,
            ),
            entry(
              Icons.settings,
              l10n.settingsTitle,
              () => _open(context, const SettingsScreen()),
            ),
            const HairlineRule(indent: BhcSpacing.edge),
          ],
        ),
      ),
    );
  }
}
