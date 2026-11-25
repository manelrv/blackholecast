import 'package:material_ui/material_ui.dart';

import '../../domain/folder.dart';
import '../../l10n/generated/app_localizations.dart';

/// The icon tokens of a folder (D24): each wire name of [FolderIcon] maps to
/// one of the app's own Material icons (outlined, so they sit quietly next to
/// the text like the list colour markers). The folder colour is the smart list
/// palette (`BhcColors.listMarker`).
abstract final class BhcFolderIcons {
  static const Map<FolderIcon, IconData> _icons = {
    FolderIcon.folder: Icons.folder_outlined,
    FolderIcon.star: Icons.star_border,
    FolderIcon.heart: Icons.favorite_border,
    FolderIcon.news: Icons.newspaper,
    FolderIcon.tech: Icons.memory,
    FolderIcon.sports: Icons.sports_soccer_outlined,
    FolderIcon.music: Icons.music_note_outlined,
    FolderIcon.kids: Icons.child_care_outlined,
    FolderIcon.learn: Icons.school_outlined,
    FolderIcon.comedy: Icons.theater_comedy_outlined,
  };

  /// The icon drawn for [icon].
  static IconData icon(FolderIcon icon) => _icons[icon]!;

  /// The localized name of [icon] (its tooltip and semantic label).
  static String label(AppLocalizations l10n, FolderIcon icon) => switch (icon) {
    FolderIcon.folder => l10n.folderIconFolder,
    FolderIcon.star => l10n.folderIconStar,
    FolderIcon.heart => l10n.folderIconHeart,
    FolderIcon.news => l10n.folderIconNews,
    FolderIcon.tech => l10n.folderIconTech,
    FolderIcon.sports => l10n.folderIconSports,
    FolderIcon.music => l10n.folderIconMusic,
    FolderIcon.kids => l10n.folderIconKids,
    FolderIcon.learn => l10n.folderIconLearn,
    FolderIcon.comedy => l10n.folderIconComedy,
  };
}
