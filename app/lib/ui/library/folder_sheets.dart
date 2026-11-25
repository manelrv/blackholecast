import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/folder.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../lists/smart_list_labels.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_folder_icons.dart';
import '../theme/bhc_tokens.dart';

/// Asks for a folder name (1 to 40 characters). [initial] is the current name
/// when renaming; [confirmLabel] is the button ("Create" or "Save"). Returns
/// the trimmed name, or null when cancelled.
Future<String?> showFolderNameDialog(
  BuildContext context, {
  String initial = '',
  required String confirmLabel,
  required String title,
}) => showDialog<String>(
  context: context,
  builder: (_) => _FolderNameDialog(
    initial: initial,
    confirmLabel: confirmLabel,
    title: title,
  ),
);

class _FolderNameDialog extends StatefulWidget {
  const _FolderNameDialog({
    required this.initial,
    required this.confirmLabel,
    required this.title,
  });

  final String initial;
  final String confirmLabel;
  final String title;

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _valid => _name.text.trim().isNotEmpty;

  void _submit() {
    if (_valid) Navigator.of(context).pop(_name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('folder-name'),
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        inputFormatters: [
          LengthLimitingTextInputFormatter(maxFolderNameLength),
        ],
        decoration: InputDecoration(
          labelText: l10n.folderNameLabel,
          helperText: l10n.folderNameHelper,
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.dialogCancel),
        ),
        TextButton(
          onPressed: _valid ? _submit : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Asks to delete [name]; true when confirmed.
Future<bool> confirmFolderDelete(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.folderDeleteTitle),
      content: Text(l10n.folderDeleteBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.dialogCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.folderDeleteConfirm),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// The colour tokens of the smart list palette; null when dismissed.
Future<SmartListColour?> showFolderColourSheet(
  BuildContext context,
  SmartListColour current,
) {
  final l10n = AppLocalizations.of(context);
  return showModalBottomSheet<SmartListColour>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          BhcSpacing.edge,
          0,
          BhcSpacing.edge,
          BhcSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.folderColour,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: BhcSpacing.md),
            Wrap(
              spacing: BhcSpacing.md,
              runSpacing: BhcSpacing.sm,
              children: [
                for (final c in SmartListColour.values)
                  ColourSwatch(
                    key: ValueKey('folder-colour-${c.name}'),
                    colour: c,
                    label: smartListColourName(l10n, c),
                    selected: c == current,
                    onTap: () => Navigator.of(context).pop(c),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// The icon tokens; null when dismissed.
Future<FolderIcon?> showFolderIconSheet(
  BuildContext context,
  FolderIcon current,
  SmartListColour colour,
) {
  final l10n = AppLocalizations.of(context);
  return showModalBottomSheet<FolderIcon>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final colors = BhcColors.of(context);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            0,
            BhcSpacing.edge,
            BhcSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.folderIcon,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: BhcSpacing.md),
              Wrap(
                spacing: BhcSpacing.sm,
                runSpacing: BhcSpacing.sm,
                children: [
                  for (final i in FolderIcon.values)
                    IconButton(
                      key: ValueKey('folder-icon-${i.name}'),
                      tooltip: BhcFolderIcons.label(l10n, i),
                      isSelected: i == current,
                      style: IconButton.styleFrom(
                        side: BorderSide(
                          color: i == current
                              ? colors.text
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      icon: Icon(
                        BhcFolderIcons.icon(i),
                        color: colors.listMarker(colour),
                      ),
                      onPressed: () => Navigator.of(context).pop(i),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// "Move to folder": the sheet of the folders (the current one checked), New
/// folder, and Remove from folder when [podcast] is in one. Moves the podcast
/// and says what happened; only the membership is written, never a folder
/// (except New folder, which creates one first).
Future<void> showMoveToFolderSheet(
  BuildContext context,
  WidgetRef ref,
  Podcast podcast,
) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final repo = ref.read(folderRepositoryProvider);
  final folders = ref.read(foldersProvider).value ?? const <Folder>[];
  final memberships = ref.read(folderMembershipsProvider).value ?? const {};
  final current = memberships[normalizeFeedUrl(podcast.feedUrl).toString()];
  final choice = await showModalBottomSheet<_MoveChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _MoveSheet(folders: folders, current: current),
  );
  if (choice == null || !context.mounted) return;
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    switch (choice) {
      case _MoveTo(:final folder):
        await repo.setFolder(podcast.feedUrl, folder.id);
        say(l10n.folderMovedTo(folder.name));
      case _MoveRemove():
        await repo.setFolder(podcast.feedUrl, null);
        say(l10n.folderRemoved);
      case _MoveNew():
        final name = await showFolderNameDialog(
          context,
          title: l10n.folderNew,
          confirmLabel: l10n.folderCreate,
        );
        if (name == null) return;
        final folder = await repo.create(
          name: name,
          colour: SmartListColour.mist,
          icon: FolderIcon.folder,
        );
        await repo.setFolder(podcast.feedUrl, folder.id);
        say(l10n.folderMovedTo(folder.name));
    }
  } on Object {
    say(l10n.folderCouldNotMove);
  }
}

sealed class _MoveChoice {
  const _MoveChoice();
}

class _MoveTo extends _MoveChoice {
  const _MoveTo(this.folder);
  final Folder folder;
}

class _MoveNew extends _MoveChoice {
  const _MoveNew();
}

class _MoveRemove extends _MoveChoice {
  const _MoveRemove();
}

class _MoveSheet extends StatelessWidget {
  const _MoveSheet({required this.folders, required this.current});

  final List<Folder> folders;
  final String? current;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              BhcSpacing.edge,
              0,
              BhcSpacing.edge,
              BhcSpacing.sm,
            ),
            child: Text(
              l10n.folderMoveSheetTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final f in folders)
            ListTile(
              key: ValueKey('move-folder-${f.id}'),
              leading: Icon(
                BhcFolderIcons.icon(f.icon),
                color: BhcColors.of(context).listMarker(f.colour),
              ),
              title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: f.id == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop(_MoveTo(f)),
            ),
          ListTile(
            key: const ValueKey('move-new-folder'),
            leading: const Icon(Icons.add),
            title: Text(l10n.folderNew),
            onTap: () => Navigator.of(context).pop(const _MoveNew()),
          ),
          if (current != null)
            ListTile(
              key: const ValueKey('move-remove'),
              leading: const Icon(Icons.folder_off_outlined),
              title: Text(l10n.folderRemoveFrom),
              onTap: () => Navigator.of(context).pop(const _MoveRemove()),
            ),
        ],
      ),
    );
  }
}
