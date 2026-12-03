import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../domain/transcription_model.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../../state/providers.dart';
import '../account/sync_text.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../transcripts/auto_transcription_status.dart';
import '../transcripts/generated_transcripts_screen.dart';
import '../transcripts/mac_queue_list.dart';
import '../widgets/format_bytes.dart';
import 'account_screen.dart';
import 'transcription_models_section.dart' show modelName;

/// Settings > Transcription (S3, S6, S7, S12; design 02 frames a and c).
///
/// **On the Mac** (`PlatformServices.autoTranscription`): the switch of the
/// general setting (device only, never synced), what it does (while the app is
/// open, temporary audio, the model in use, shared with the other devices and
/// usually needs an account), the model row (name, size, *Change…* to
/// Settings > Storage), "Open BlackholeCast at login" (macOS 13+ only), the
/// queue status line and the way to the Transcripts section. **On every other device**: no switch; a read-only
/// "your Mac does it" status, the sync state (or the need for an account), the
/// inferred queue of the Mac (`MacQueueList`) and the way to the Transcripts
/// section. Both show the synced transcripts and
/// the estimated space used out of the server quota.
class TranscriptionSettingsSection extends ConsumerWidget {
  const TranscriptionSettingsSection({super.key, this.onChangeModel});

  /// Takes the user to the model choice (Settings > Storage).
  final VoidCallback? onChangeModel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final mac = ref.watch(platformServicesProvider).autoTranscription;
    final computer = ref.watch(desktopKindProvider) == DesktopKind.computer;
    final entries =
        ref.watch(generatedTranscriptEntriesProvider).value ??
        const <GeneratedTranscriptEntry>[];
    final signedIn = ref.watch(accountStateProvider).value is SignedIn;
    final link = ListTile(
      key: const ValueKey('settings-transcripts-link'),
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      title: Text(l10n.transcriptsTitle),
      subtitle: Text(transcriptsSummaryText(l10n, locale, entries)),
      trailing: Icon(Icons.chevron_right, color: BhcColors.of(context).muted),
      onTap: () => openGeneratedTranscripts(context),
    );
    if (mac) {
      final setting = ref.watch(autoTranscriptionSettingProvider).value;
      final model =
          ref.watch(defaultTranscriptionModelProvider).value ??
          TranscriptionModelId.standard;
      // Null where the system has no login item (macOS 12): no row.
      final login = ref.watch(openAtLoginProvider).value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const ValueKey('auto-transcription-switch'),
            title: Text(l10n.autoTranscribeTitle),
            subtitle: Text(l10n.autoTranscribeHint),
            value: setting?.enabled ?? false,
            onChanged: ref
                .read(autoTranscriptionPreferencesProvider)
                .setEnabled,
          ),
          _Info(
            icon: Icons.desktop_mac_outlined,
            text: computer
                ? l10n.autoTranscribeInfoOpenComputer
                : l10n.autoTranscribeInfoOpen,
          ),
          _Info(
            icon: Icons.download_outlined,
            text: l10n.autoTranscribeInfoTemporary,
          ),
          _Info(
            icon: Icons.memory,
            text: l10n.autoTranscribeInfoModel(modelName(l10n, model)),
          ),
          _Info(icon: Icons.sync, text: l10n.autoTranscribeInfoShared),
          ListTile(
            key: const ValueKey('auto-transcription-model'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            title: Text(l10n.autoTranscribeModelTitle),
            subtitle: Text(
              l10n.autoTranscribeModelValue(
                modelName(l10n, model),
                formatBytes(transcriptionModel(model).bytes, locale),
              ),
            ),
            trailing: TextButton(
              key: const ValueKey('auto-transcription-model-change'),
              onPressed: onChangeModel,
              child: Text(l10n.autoTranscribeModelChange),
            ),
          ),
          if (login != null)
            SwitchListTile(
              key: const ValueKey('auto-transcription-login'),
              title: Text(l10n.autoTranscribeOpenAtLoginTitle),
              subtitle: Text(l10n.autoTranscribeOpenAtLoginHint),
              value: login,
              onChanged: ref.read(openAtLoginProvider.notifier).set,
            ),
          const AutoTranscriptionStatusLine(
            key: ValueKey('auto-transcription-status'),
          ),
          link,
        ],
      );
    }
    final sync =
        ref.watch(syncStatusProvider).value ??
        ref.read(syncControllerProvider).status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          key: const ValueKey('auto-transcription-readonly'),
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.desktop_mac_outlined,
                size: 24,
                color: BhcColors.of(context).text,
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      computer
                          ? l10n.autoTranscribeReadOnlyTitleComputer
                          : l10n.autoTranscribeReadOnlyTitle,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      computer
                          ? l10n.autoTranscribeReadOnlyBodyComputer
                          : l10n.autoTranscribeReadOnlyBody,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: BhcColors.of(context).muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (signedIn)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            title: Text(l10n.autoTranscribeSyncLabel),
            subtitle: Text(
              syncStatusText(l10n, sync, ref.read(accountClockProvider)()),
            ),
          )
        else
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            title: Text(l10n.autoTranscribeNeedsAccountTitle),
            subtitle: Text(
              computer
                  ? l10n.autoTranscribeNeedsAccountBodyComputer
                  : l10n.autoTranscribeNeedsAccountBody,
            ),
            trailing: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const AccountScreen()),
              ),
              child: Text(l10n.accountSignIn),
            ),
          ),
        const MacQueueList(),
        link,
      ],
    );
  }
}

/// One line of the explanation: a small icon and a muted sentence.
class _Info extends StatelessWidget {
  const _Info({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      BhcSpacing.edge,
      BhcSpacing.xs,
      BhcSpacing.edge,
      BhcSpacing.xs,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: BhcColors.of(context).text),
        const SizedBox(width: BhcSpacing.md),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: BhcColors.of(context).muted),
          ),
        ),
      ],
    ),
  );
}
