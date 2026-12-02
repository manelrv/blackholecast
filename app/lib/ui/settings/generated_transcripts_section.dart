import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/transcript.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/transcript_entry.dart'
    show playingGeneratedTranscriptProvider;
import '../theme/bhc_tokens.dart';
import '../widgets/format_bytes.dart';

/// Settings > Storage: the transcripts generated on this device, kept when a
/// download is deleted (transcripts more S4): how many and how much space, and
/// "Delete all" after a confirmation.
class GeneratedTranscriptsRow extends ConsumerWidget {
  const GeneratedTranscriptsRow({super.key});

  Future<void> _confirmDeleteAll(
    BuildContext context,
    WidgetRef ref,
    GeneratedTranscriptsUsage usage,
  ) async {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.generatedDeleteAllTitle),
        content: Text(
          l10n.generatedDeleteAllBody(formatBytes(usage.bytes, locale)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            key: const ValueKey('generated-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.generatedDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    var failed = false;
    try {
      await ref.read(episodeTranscriptsProvider).deleteAllGenerated();
    } catch (_) {
      // The files are gone here but a sync tombstone failed.
      failed = true;
    }
    // The user may have left the screen while it ran.
    if (!context.mounted) return;
    ref.invalidate(generatedTranscriptsUsageProvider);
    ref.invalidate(playingGeneratedTranscriptProvider);
    if (failed) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.transcriptsDeleteFailed)),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final usage =
        ref.watch(generatedTranscriptsUsageProvider).value ??
        const GeneratedTranscriptsUsage(count: 0, bytes: 0);
    return ListTile(
      key: const ValueKey('generated-transcripts-row'),
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      title: Text(l10n.settingsGeneratedTranscripts),
      subtitle: Text(
        l10n.settingsGeneratedTranscriptsUsage(
          usage.count,
          formatBytes(usage.bytes, locale),
        ),
      ),
      trailing: usage.count == 0
          ? null
          : TextButton.icon(
              key: const ValueKey('generated-transcripts-delete-all'),
              onPressed: () => _confirmDeleteAll(context, ref, usage),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: Text(l10n.generatedDeleteAll),
            ),
    );
  }
}
