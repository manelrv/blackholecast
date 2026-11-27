import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../widgets/screen_header.dart';
import '../widgets/readable_width.dart';
import 'account_section.dart';

/// The account details: sign in, the email, sync status, Sync now, Sign out
/// and Delete account. Opened from the You account card and from the Account
/// row of Settings.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ReadableInset(
          builder: (context, inset) => SingleChildScrollView(
            padding: inset,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenHeader(
                  title: l10n.settingsAccount,
                  titleKey: const ValueKey('account-title'),
                ),
                const AccountSection(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
