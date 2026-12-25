import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/folder.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import 'app_shell.dart' show ShellTab, shellTabIcons;

/// Width of the sidebar (artboard 02 of the adaptive layout).
const double shellSidebarWidth = 232;

/// The sidebar of wide windows (expanded and large, S5): the five
/// destinations, then the library as a tree: an All entry, the folders (each
/// opens its screen and unfolds to its podcasts) and the podcasts in no
/// folder. A control at the top folds it into the rail.
///
/// It only reports taps; the shell opens the screens inside the Library
/// destination.
class ShellSidebar extends ConsumerStatefulWidget {
  const ShellSidebar({
    super.key,
    required this.selected,
    required this.labels,
    required this.onSelect,
    required this.onCollapse,
    required this.onOpenAll,
    required this.onOpenTranscripts,
    required this.onOpenMyFiles,
    required this.onOpenHistory,
    required this.onOpenFolder,
    required this.onOpenPodcast,
  });

  final ShellTab selected;

  /// The label of each destination, in [ShellTab] order.
  final List<String> labels;
  final ValueChanged<ShellTab> onSelect;
  final VoidCallback onCollapse;
  final VoidCallback onOpenAll;

  /// Opens the Transcripts section (only where the Mac queue exists).
  final VoidCallback onOpenTranscripts;

  /// Opens My files (S5), under the folders.
  final VoidCallback onOpenMyFiles;

  /// Opens the listening history (I25), right under My files.
  final VoidCallback onOpenHistory;
  final ValueChanged<Folder> onOpenFolder;
  final ValueChanged<Podcast> onOpenPodcast;

  @override
  ConsumerState<ShellSidebar> createState() => _ShellSidebarState();
}

class _ShellSidebarState extends ConsumerState<ShellSidebar> {
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final layout = ref.watch(libraryLayoutProvider);
    final myFilesCount = ref.watch(
      localFilesProvider.select((a) => a.value?.length ?? 0),
    );
    return Container(
      key: const ValueKey('sidebar'),
      width: shellSidebarWidth,
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(right: BorderSide(color: colors.hairline)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BhcSpacing.lg,
                BhcSpacing.sm,
                BhcSpacing.xs,
                BhcSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.appTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('sidebar-collapse'),
                    tooltip: l10n.shellSidebarCollapse,
                    onPressed: widget.onCollapse,
                    icon: const Icon(Icons.keyboard_double_arrow_left),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  BhcSpacing.md,
                  0,
                  BhcSpacing.md,
                  BhcSpacing.md,
                ),
                children: [
                  for (final tab in ShellTab.values)
                    _Item(
                      key: ValueKey('sidebar-nav-${tab.name}'),
                      icon: tab == widget.selected
                          ? shellTabIcons[tab.index].$2
                          : shellTabIcons[tab.index].$1,
                      label: widget.labels[tab.index],
                      selected: tab == widget.selected,
                      onTap: () => widget.onSelect(tab),
                    ),
                  if (ref.watch(platformServicesProvider).autoTranscription)
                    _Item(
                      key: const ValueKey('sidebar-transcripts'),
                      icon: Icons.subtitles_outlined,
                      label: l10n.transcriptsTitle,
                      onTap: widget.onOpenTranscripts,
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BhcSpacing.md,
                      BhcSpacing.lg,
                      BhcSpacing.md,
                      BhcSpacing.sm,
                    ),
                    child: Text(
                      l10n.shellSidebarFolders,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: colors.muted, letterSpacing: 1.2),
                    ),
                  ),
                  _Item(
                    key: const ValueKey('sidebar-all'),
                    icon: Icons.grid_view,
                    label: l10n.shellSidebarAll,
                    onTap: widget.onOpenAll,
                  ),
                  for (final entry in layout.folders) ...[
                    _Item(
                      key: ValueKey('sidebar-folder-${entry.folder.id}'),
                      leading: Container(
                        width: 10,
                        height: 10,
                        margin: const EdgeInsets.all(BhcSpacing.xs),
                        decoration: BoxDecoration(
                          color: colors.listMarker(entry.folder.colour),
                          shape: BoxShape.circle,
                        ),
                      ),
                      label: entry.folder.name,
                      count: entry.podcasts.length,
                      onTap: () => widget.onOpenFolder(entry.folder),
                      trailing: entry.podcasts.isEmpty
                          ? null
                          : IconButton(
                              key: ValueKey(
                                'sidebar-folder-toggle-${entry.folder.id}',
                              ),
                              tooltip: _open.contains(entry.folder.id)
                                  ? l10n.shellFolderCollapse
                                  : l10n.shellFolderExpand,
                              iconSize: 18,
                              onPressed: () => setState(() {
                                if (!_open.remove(entry.folder.id)) {
                                  _open.add(entry.folder.id);
                                }
                              }),
                              icon: Icon(
                                _open.contains(entry.folder.id)
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                              ),
                            ),
                    ),
                    if (_open.contains(entry.folder.id))
                      Container(
                        margin: const EdgeInsets.only(left: 22, bottom: 4),
                        padding: const EdgeInsets.only(left: 6),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(color: colors.hairline),
                          ),
                        ),
                        child: Column(
                          children: [
                            for (final p in entry.podcasts)
                              _podcast(p, widget.onOpenPodcast),
                          ],
                        ),
                      ),
                  ],
                  _Item(
                    key: const ValueKey('sidebar-my-files'),
                    icon: Icons.audio_file_outlined,
                    label: l10n.myFilesTitle,
                    count: myFilesCount == 0 ? null : myFilesCount,
                    onTap: widget.onOpenMyFiles,
                  ),
                  _Item(
                    key: const ValueKey('sidebar-history'),
                    icon: Icons.history,
                    label: l10n.historyTitle,
                    onTap: widget.onOpenHistory,
                  ),
                  for (final p in layout.loose)
                    _podcast(p, widget.onOpenPodcast),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _podcast(Podcast p, ValueChanged<Podcast> onTap) => _Item(
    key: ValueKey('sidebar-podcast-${p.feedUrl}'),
    leading: CoverImage(
      url: p.imageUrl,
      size: 28,
      radius: BhcShapes.of(context).row * 0.8,
    ),
    label: p.title,
    onTap: () => onTap(p),
  );
}

/// One row of the sidebar: icon (or [leading]), label, optional count and
/// trailing control. Selected = the text colour on a `raised` fill.
class _Item extends StatelessWidget {
  const _Item({
    super.key,
    this.icon,
    this.leading,
    required this.label,
    this.selected = false,
    this.count,
    this.trailing,
    required this.onTap,
  });

  final IconData? icon;
  final Widget? leading;
  final String label;
  final bool selected;
  final int? count;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final color = selected ? colors.text : colors.muted;
    final text = Theme.of(context).textTheme.bodyMedium;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? colors.raised : Colors.transparent,
        shape: BhcShapes.of(context).border(BhcShapes.of(context).card),
        child: InkWell(
          customBorder: BhcShapes.of(context)
              .border(BhcShapes.of(context).card),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: BhcSpacing.touch),
            child: Padding(
              padding: const EdgeInsets.only(left: BhcSpacing.md),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Center(
                      child: leading ?? Icon(icon, size: 22, color: color),
                    ),
                  ),
                  const SizedBox(width: BhcSpacing.md),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text?.copyWith(
                        color: color,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                  if (count != null)
                    Padding(
                      padding: const EdgeInsets.only(left: BhcSpacing.sm),
                      child: Text(
                        '$count',
                        style: text?.copyWith(color: colors.muted),
                      ),
                    ),
                  trailing ?? const SizedBox(width: BhcSpacing.md),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
