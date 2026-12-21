import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../opml/opml_flows.dart';
import '../theme/bhc_tokens.dart';
import 'data_export_flow.dart';
import 'data_import_flow.dart';

/// Settings > Subscriptions and data: OPML import and export, and exporting or
/// importing all the data.
class DataSettings extends ConsumerWidget {
  const DataSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Builder(
          builder: (entryContext) => ListTile(
            key: const ValueKey('settings-opml-import'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            leading: const Icon(Icons.file_download_outlined),
            title: Text(l10n.opmlImportAction),
            subtitle: Text(l10n.settingsImportOpmlHint),
            onTap: () => startOpmlImport(entryContext, ref),
          ),
        ),
        Builder(
          builder: (entryContext) => ListTile(
            key: const ValueKey('settings-opml-export'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            leading: const Icon(Icons.file_upload_outlined),
            title: Text(l10n.settingsExportOpml),
            subtitle: Text(l10n.settingsExportOpmlHint),
            onTap: () => exportOpmlSubscriptions(entryContext, ref),
          ),
        ),
        Builder(
          builder: (entryContext) => ListTile(
            key: const ValueKey('settings-export-all'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
            ),
            leading: const Icon(Icons.folder_zip_outlined),
            title: Text(l10n.settingsExportAllData),
            subtitle: Text(l10n.settingsExportAllDataHint),
            onTap: () => exportAllData(entryContext, ref),
          ),
        ),
        ListTile(
          key: const ValueKey('settings-import-all'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
          ),
          leading: const Icon(Icons.unarchive_outlined),
          title: Text(l10n.settingsImportAllData),
          subtitle: Text(l10n.settingsImportAllDataHint),
          onTap: () => importAllData(context, ref),
        ),
      ],
    );
  }
}
