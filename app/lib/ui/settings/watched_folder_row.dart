import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/watched_folder_automation.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/watched_folder.dart';
import '../theme/bhc_tokens.dart';

/// Settings > Storage (Android): the folder whose new audio files are added to
/// My files when the app opens (T7). None chosen: "Choose folder"; one chosen:
/// its name and "Stop watching"; turned off by the system: why, and "Choose
/// folder" again. Not shown where there is no folder access.
class WatchedFolderRow extends ConsumerWidget {
  const WatchedFolderRow({super.key});

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final result = await ref.read(watchedFolderProvider.notifier).choose();
    final text = result.problem != null
        ? watchedFolderProblemText(l10n, result.problem!)
        : result.added > 0
        ? l10n.watchedFolderAdded(result.added)
        : null;
    if (text != null) messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(platformServicesProvider).watchedFolder ||
        !ref.watch(watchedFolderPlatformProvider).available) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(watchedFolderProvider).value;
    final folder = state?.folder;
    final problem = state?.problem;
    final subtitle = folder != null
        ? l10n.settingsWatchedFolderSet(folder.name)
        : problem != null
        ? watchedFolderProblemText(l10n, problem)
        : l10n.settingsWatchedFolderNone;
    return ListTile(
      key: const ValueKey('settings-watched-folder'),
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      leading: const Icon(Icons.folder_open_outlined),
      title: Text(l10n.settingsWatchedFolder),
      subtitle: Text(subtitle),
      trailing: folder == null
          ? TextButton(
              key: const ValueKey('watched-folder-choose'),
              onPressed: () => _choose(context, ref),
              child: Text(l10n.settingsWatchedFolderChoose),
            )
          : TextButton(
              key: const ValueKey('watched-folder-stop'),
              onPressed: () => ref.read(watchedFolderProvider.notifier).stop(),
              child: Text(l10n.settingsWatchedFolderStop),
            ),
    );
  }
}
