import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/group_label.dart';
import '../widgets/hairline_rule.dart';
import 'about_screen.dart';
import 'account_screen.dart';
import 'report_problem_tile.dart';

/// Settings > Account and about: the account row and the About rows.
class AccountAboutSettings extends StatelessWidget {
  const AccountAboutSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
          ),
          title: Text(l10n.settingsAccount),
          trailing: Icon(
            Icons.chevron_right,
            color: BhcColors.of(context).muted,
          ),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const AccountScreen()),
          ),
        ),
        const HairlineRule(indent: BhcSpacing.edge),
        GroupLabel(l10n.settingsAbout),
        ReportProblemTile(),
        const AboutRows(),
      ],
    );
  }
}
