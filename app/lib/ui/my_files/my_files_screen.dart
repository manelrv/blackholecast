import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/local_files.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/empty_state.dart' show CollectionLoading;
import '../widgets/format_bytes.dart';
import '../widgets/readable_width.dart';
import '../widgets/screen_header.dart';
import 'my_file_row.dart';
import 'my_files_empty.dart';
import 'my_files_import_card.dart';
import 'my_files_text.dart';

/// "My files" (I42, D54): the user's own audio files, copied into the app and
/// played in the normal player. Add audio with the system picker, then the
/// list; empty, it says what the screen is and how to add files.
class MyFilesScreen extends ConsumerWidget {
  const MyFilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final filesAsync = ref.watch(localFilesProvider);
    final files = filesAsync.value ?? const <LocalFile>[];
    final bytes = ref.watch(localFilesBytesProvider).value ?? 0;
    final states =
        ref.watch(episodeStatesProvider(localFilesFeedUrl)).value ?? const {};
    final loading = !filesAsync.hasValue && !filesAsync.hasError;
    final importing = ref.watch(myFilesImportProvider.select((s) => s.running));
    final colors = BhcColors.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ReadableWidth(
              child: ScreenHeader(
                title: l10n.myFilesTitle,
                titleKey: const ValueKey('my-files-title'),
                subtitle: files.isEmpty
                    ? null
                    : l10n.myFilesCountSize(
                        files.length,
                        formatBytes(bytes, locale),
                      ),
                subtitleKey: const ValueKey('my-files-summary'),
              ),
            ),
            Expanded(
              child: loading
                  ? const CollectionLoading()
                  : ReadableInset(
                      builder: (context, inset) => ListView(
                        padding: inset.copyWith(bottom: BhcSpacing.xl),
                        children: [
                          // T9 (S9): the "Will be deleted soon" section goes
                          // here, above everything else.
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              BhcSpacing.edge,
                              BhcSpacing.sm,
                              BhcSpacing.edge,
                              0,
                            ),
                            child: FilledButton.icon(
                              key: const ValueKey('my-files-add'),
                              onPressed: importing
                                  ? null
                                  : () => unawaited(
                                      ref
                                          .read(myFilesImportProvider.notifier)
                                          .pickAndImport(),
                                    ),
                              icon: const Icon(Icons.add),
                              label: Text(l10n.myFilesAddAudio),
                            ),
                          ),
                          if (files.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                BhcSpacing.edge,
                                BhcSpacing.sm,
                                BhcSpacing.edge,
                                0,
                              ),
                              child: Text(
                                l10n.myFilesFormats(localFileFormatsText()),
                                key: const ValueKey('my-files-formats'),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.muted),
                              ),
                            ),
                          const MyFilesImportCard(),
                          if (files.isEmpty)
                            const MyFilesEmpty()
                          else ...[
                            const SizedBox(height: BhcSpacing.md),
                            for (final file in files)
                              MyFileRow(file: file, state: states[file.id]),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
