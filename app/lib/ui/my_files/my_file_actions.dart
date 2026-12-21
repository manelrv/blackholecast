import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/local_files.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';
import '../../state/providers.dart';
import 'ivoox_lookup_flow.dart';

/// What the ⋮ menu of a file of My files can do. [playNext] and [addLast]
/// queue it in Up Next, next to episodes.
enum MyFileAction {
  markPlayed,
  markUnplayed,
  playNext,
  addLast,
  lookUpIvoox,
  rename,
  delete,
}

/// Runs [action] on [file]; says so in a snackbar when it fails. The state
/// changes (played or not) are the local listening state of the file: nothing
/// is synced.
Future<void> runMyFileAction(
  BuildContext context,
  WidgetRef ref,
  LocalFile file,
  MyFileAction action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  try {
    switch (action) {
      case MyFileAction.markPlayed:
        await ref
            .read(episodeStateRepositoryProvider)
            .markPlayed(localFilesFeedUrl, file.id);
      case MyFileAction.markUnplayed:
        await ref
            .read(episodeStateRepositoryProvider)
            .markUnplayed(localFilesFeedUrl, file.id);
      case MyFileAction.playNext || MyFileAction.addLast:
        // The queue of this device only: it never leaves it (S4).
        final queue = ref.read(queueRepositoryProvider);
        final next = action == MyFileAction.playNext;
        await (next
            ? queue.playNext(file.podcast, file.episode)
            : queue.addLast(file.podcast, file.episode));
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next ? l10n.queueAddedNext : l10n.queueAddedLast),
            ),
          );
      case MyFileAction.lookUpIvoox:
        // Its own states and messages: a failure is not "did not work".
        await lookUpOnIvoox(context, ref, file);
      case MyFileAction.rename:
        final title = await showDialog<String>(
          context: context,
          builder: (_) => _RenameDialog(initial: file.displayTitle),
        );
        if (title != null) {
          await ref.read(localFileLibraryProvider).rename(file.id, title);
        }
      case MyFileAction.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.myFilesDeleteTitle(file.displayTitle)),
            content: Text(l10n.myFilesDeleteBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.dialogCancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.myFilesDelete),
              ),
            ],
          ),
        );
        if (confirmed ?? false) {
          await deleteLocalFile(
            library: ref.read(localFileLibraryProvider),
            player: ref.read(episodePlayerProvider),
            id: file.id,
          );
        }
    }
  } on Object {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.myFilesActionFailed)));
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _title = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  /// An empty title is allowed: it restores the title from the tags (or the
  /// file name).
  void _submit() => Navigator.of(context).pop(_title.text.trim());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.myFilesRename),
      content: TextField(
        key: const ValueKey('my-files-rename'),
        controller: _title,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: l10n.myFilesTitleLabel,
          helperText: l10n.myFilesRenameHelper,
          helperMaxLines: 3,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.dialogCancel),
        ),
        TextButton(onPressed: _submit, child: Text(l10n.myFilesSave)),
      ],
    );
  }
}
