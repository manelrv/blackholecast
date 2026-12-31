import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../../domain/account_repository.dart';
import '../../domain/problem_report.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// "Report a problem" (S2 of `odd/tasks/error-visibility.md`): opens the
/// user's mail app with a draft to us and a diagnostic block they can read and
/// edit first (with the type and code of the recent errors, S15, never their
/// messages). Without a mail app, a dialog shows the block with a Copy
/// button.
class ReportProblemTile extends ConsumerWidget {
  const ReportProblemTile({super.key});

  Future<void> _report(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final systemLocales = WidgetsBinding.instance.platformDispatcher.locales;
    final systemLanguage = systemLocales.isEmpty
        ? 'none'
        : systemLocales.first.toLanguageTag();
    final host = Uri.tryParse(searchApiUrl.trim())?.host;
    final recentErrors = await ref.read(recentErrorStoreProvider).recent();
    if (!context.mounted) return;
    final diagnostics = buildDiagnostics(
      appVersion: appVersion,
      appBuild: appBuild,
      platform: ref.read(platformDescriptionProvider),
      language: language,
      systemLanguage: systemLanguage,
      serverHost: host == null || host.isEmpty ? null : host,
      signedIn: ref.read(accountStateProvider).value is SignedIn,
      sync:
          ref.read(syncStatusProvider).value ??
          ref.read(syncControllerProvider).status,
      now: ref.read(accountClockProvider)().toUtc(),
      recentErrors: recentErrors,
    );
    final link = problemReportMailto(
      address: reportAddress,
      subject: l10n.reportProblemSubject,
      prompt: l10n.reportProblemPrompt,
      diagnostics: diagnostics,
    );
    final opened = await ref.read(mailLinkOpenerProvider).open(link);
    if (opened || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.reportProblemNoMailTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.reportProblemNoMailBody(reportAddress)),
              const SizedBox(height: BhcSpacing.md),
              SelectableText(
                diagnostics,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.dialogCancel),
          ),
          FilledButton(
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: diagnostics)));
              Navigator.of(context).pop();
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(l10n.reportProblemCopied)));
            },
            child: Text(l10n.reportProblemCopy),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      leading: const Icon(Icons.flag_outlined),
      title: Text(AppLocalizations.of(context).reportProblem),
      trailing: Icon(Icons.chevron_right, color: BhcColors.of(context).muted),
      onTap: () => unawaited(_report(context, ref)),
    );
  }
}
