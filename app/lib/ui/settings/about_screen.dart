import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart'
    show externalLinkOpenerProvider, platformServicesProvider;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../welcome/welcome_flow.dart';
import '../widgets/screen_header.dart';
import '../widgets/readable_width.dart';

/// The Ko-fi page of the project (donations; nothing is unlocked by them).
const supportUrl = 'https://ko-fi.com/blackholecast';

/// The privacy policy page in the app's language (T14: both stores want a
/// link inside the app). English for any other language.
String privacyPolicyUrl(Locale locale) => switch (locale.languageCode) {
  'es' => 'https://blackholecast.com/es/privacidad/',
  'ca' => 'https://blackholecast.com/ca/privadesa/',
  _ => 'https://blackholecast.com/privacy/',
};

/// Version, the open-source licenses page, the privacy policy link, the
/// support link (Windows and Linux only) and the privacy line: the body of the About screen and of the About section of
/// Settings.
class AboutRows extends ConsumerWidget {
  const AboutRows({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final muted = BhcColors.of(context).muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
          ),
          title: Text(l10n.aboutVersion(appVersion, appBuild)),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
          ),
          title: Text(l10n.aboutLicenses),
          trailing: Icon(Icons.chevron_right, color: muted),
          onTap: () => showLicensePage(
            context: context,
            applicationName: l10n.appTitle,
            applicationVersion: '$appVersion ($appBuild)',
          ),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
          ),
          title: Text(l10n.aboutPrivacyPolicy),
          trailing: Icon(Icons.open_in_new, color: muted),
          onTap: () => unawaited(
            ref
                .read(externalLinkOpenerProvider)
                .open(privacyPolicyUrl(Localizations.localeOf(context))),
          ),
        ),
        if (ref.watch(platformServicesProvider).supportLink)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            title: Text(l10n.aboutSupport),
            trailing: Icon(Icons.open_in_new, color: muted),
            onTap: () => unawaited(
              ref.read(externalLinkOpenerProvider).open(supportUrl),
            ),
          ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
          ),
          title: Text(l10n.aboutShowWelcome),
          trailing: Icon(Icons.chevron_right, color: muted),
          onTap: () => unawaited(showWelcome(context, ref)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.sm,
            BhcSpacing.edge,
            BhcSpacing.md,
          ),
          child: Text(
            l10n.aboutPrivacy,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: muted),
          ),
        ),
      ],
    );
  }
}

/// The About screen opened from the You tab.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ReadableInset(
          builder: (context, inset) => ListView(
            padding: inset,
            children: [
              ScreenHeader(
                title: l10n.settingsAbout,
                titleKey: const ValueKey('about-title'),
              ),
              const AboutRows(),
            ],
          ),
        ),
      ),
    );
  }
}
