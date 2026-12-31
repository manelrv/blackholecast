import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/watched_folder_automation.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/watched_folder.dart';
import '../my_files/my_files_text.dart';
import '../theme/bhc_tokens.dart';

/// Settings > Storage (Android): the folder whose new audio files are added to
/// My files when the app opens (T7). None chosen: "Choose folder"; one chosen:
/// its name and "Stop watching"; turned off by the system: why, and "Choose
/// folder" again. Not shown where there is no folder access.
class WatchedFolderRow extends ConsumerWidget {
  const WatchedFolderRow({super.key});

  /// The system picker, then, when the folder already holds audio, the
  /// question of what to do with it. What the choice did is told by
  /// `WatchedFolderAutomation`, on whatever screen shows.
  Future<void> _choose(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return ref
        .read(watchedFolderProvider.notifier)
        .choose(
          // Settings may be gone while the system picker was open: then there
          // is nobody to ask, and the choice is cancelled (the new permission
          // is given back).
          addExisting: (folder, count) async => !context.mounted
              ? null
              : showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(l10n.watchedFolderExistingTitle),
                    content: Text(
                      l10n.watchedFolderExistingBody(count, folder.name),
                    ),
                    actions: [
                      TextButton(
                        key: const ValueKey('watched-folder-cancel'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(l10n.dialogCancel),
                      ),
                      TextButton(
                        key: const ValueKey('watched-folder-only-new'),
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text(l10n.watchedFolderOnlyNew),
                      ),
                      TextButton(
                        key: const ValueKey('watched-folder-add-all'),
                        onPressed: () => Navigator.of(context).pop(true),
                        child: Text(l10n.watchedFolderAddAll),
                      ),
                    ],
                  ),
                ),
        );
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
      isThreeLine: true,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle),
          // What a watched folder takes, as under Add audio.
          Text(l10n.myFilesFormats(localFileCommonFormatsText())),
          // Under the text, not as the tile's trailing widget: on a narrow
          // pane with large text that left the words one letter per line.
          if (folder == null)
            TextButton(
              key: const ValueKey('watched-folder-choose'),
              onPressed: () => _choose(context, ref),
              child: Text(l10n.settingsWatchedFolderChoose),
            )
          else
            TextButton(
              key: const ValueKey('watched-folder-stop'),
              onPressed: () => ref.read(watchedFolderProvider.notifier).stop(),
              child: Text(l10n.settingsWatchedFolderStop),
            ),
        ],
      ),
    );
  }
}
