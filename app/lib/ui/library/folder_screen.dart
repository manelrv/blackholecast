import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/folder.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_folder_icons.dart';
import '../theme/bhc_tokens.dart';
import 'folder_sheets.dart';
import 'library_screen.dart' show SliverPodcastGrid;

enum _FolderAction { rename, colour, icon, earlier, later, delete }

/// A folder (D24): its podcasts as in the library, and its actions: Play new,
/// Rename, Colour, Icon, Move earlier / later in the order and Delete (the
/// podcasts become loose). It closes itself when the folder is deleted, here
/// or on another device.
class FolderScreen extends ConsumerStatefulWidget {
  const FolderScreen({super.key, required this.folderId, this.now});

  final String folderId;

  /// Clock for the new-episode dots; defaults to the current time.
  final DateTime Function()? now;

  @override
  ConsumerState<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends ConsumerState<FolderScreen> {
  bool _closing = false;

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _playNew() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final added = await ref.read(folderPlayNewProvider)(widget.folderId);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.folderPlayNewAdded(added))));
    } on Object {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.folderSaveFailed)));
    }
  }

  Future<void> _edit(Folder folder, Folder Function(Folder) change) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(folderRepositoryProvider).update(change(folder));
    } on Object {
      if (mounted) _say(l10n.folderSaveFailed);
    }
  }

  Future<void> _onAction(_FolderAction action, Folder folder) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(folderRepositoryProvider);
    switch (action) {
      case _FolderAction.rename:
        final name = await showFolderNameDialog(
          context,
          initial: folder.name,
          title: l10n.folderRename,
          confirmLabel: l10n.folderSave,
        );
        if (name != null && mounted) {
          await _edit(folder, (f) => f.copyWith(name: name));
        }
      case _FolderAction.colour:
        final colour = await showFolderColourSheet(context, folder.colour);
        if (colour != null && mounted) {
          await _edit(folder, (f) => f.copyWith(colour: colour));
        }
      case _FolderAction.icon:
        final icon = await showFolderIconSheet(
          context,
          folder.icon,
          folder.colour,
        );
        if (icon != null && mounted) {
          await _edit(folder, (f) => f.copyWith(icon: icon));
        }
      case _FolderAction.earlier:
        await _guard(() => repo.move(folder.id, -1));
      case _FolderAction.later:
        await _guard(() => repo.move(folder.id, 1));
      case _FolderAction.delete:
        if (await confirmFolderDelete(context) && mounted) {
          // The screen closes itself once the folder is gone.
          await _guard(() => repo.delete(folder.id));
        }
    }
  }

  Future<void> _guard(Future<void> Function() write) async {
    final l10n = AppLocalizations.of(context);
    try {
      await write();
    } on Object {
      if (mounted) _say(l10n.folderSaveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final layout = ref.watch(libraryLayoutProvider);
    final index = layout.folders.indexWhere(
      (e) => e.folder.id == widget.folderId,
    );
    if (index < 0) {
      // Deleted (here or elsewhere): leave once, after this frame.
      if (!_closing && ref.watch(foldersProvider).hasValue) {
        _closing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(Navigator.of(context).maybePop());
        });
      }
      return const Scaffold();
    }
    final entry = layout.folders[index];
    final folder = entry.folder;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(
              BhcFolderIcons.icon(folder.icon),
              size: 22,
              color: colors.listMarker(folder.colour),
            ),
            const SizedBox(width: BhcSpacing.sm),
            Expanded(
              child: Text(
                folder.name,
                key: const ValueKey('folder-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('folder-play-new'),
            tooltip: l10n.folderPlayNew,
            icon: const Icon(Icons.playlist_add),
            onPressed: () => unawaited(_playNew()),
          ),
          PopupMenuButton<_FolderAction>(
            key: const ValueKey('folder-menu'),
            tooltip: l10n.moreOptions,
            onSelected: (a) => unawaited(_onAction(a, folder)),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _FolderAction.rename,
                child: Text(l10n.folderRename),
              ),
              PopupMenuItem(
                value: _FolderAction.colour,
                child: Text(l10n.folderColour),
              ),
              PopupMenuItem(
                value: _FolderAction.icon,
                child: Text(l10n.folderIcon),
              ),
              PopupMenuItem(
                value: _FolderAction.earlier,
                enabled: index > 0,
                child: Text(l10n.folderMoveEarlier),
              ),
              PopupMenuItem(
                value: _FolderAction.later,
                enabled: index < layout.folders.length - 1,
                child: Text(l10n.folderMoveLater),
              ),
              PopupMenuItem(
                value: _FolderAction.delete,
                child: Text(l10n.folderDelete),
              ),
            ],
          ),
        ],
      ),
      body: entry.podcasts.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(BhcSpacing.xl),
                child: Text(
                  l10n.folderEmpty,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
            )
          : CustomScrollView(
              slivers: [
                const SliverToBoxAdapter(
                  child: SizedBox(height: BhcSpacing.md),
                ),
                SliverPodcastGrid(podcasts: entry.podcasts, now: widget.now),
              ],
            ),
    );
  }
}
