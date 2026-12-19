import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart' show EpisodeState;
import '../../domain/local_files.dart';
import '../../domain/my_files_view.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';
import '../../state/my_files_auto_delete.dart';
import '../../state/providers.dart';
import '../shell/window_size.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/empty_state.dart' show CollectionLoading;
import '../widgets/format_bytes.dart';
import '../widgets/readable_width.dart';
import '../widgets/screen_header.dart';
import 'my_file_row.dart';
import 'my_files_controls.dart';
import 'my_files_group_header.dart';
import 'my_files_drop_zone.dart';
import 'my_files_empty.dart';
import 'my_files_import_card.dart';
import 'my_files_soon_section.dart';
import 'my_files_table.dart';
import 'my_files_text.dart';

/// The route name of the My files screen when it is pushed over the shell, so
/// an incoming file does not stack a second one.
const myFilesRouteName = 'my-files';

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
        ref.watch(episodeStatesProvider(localFilesFeedUrl)).value ??
        const <String, EpisodeState>{};
    final viewAsync = ref.watch(myFilesViewProvider);
    final view = viewAsync.value ?? const MyFilesView();
    final loading =
        (!filesAsync.hasValue && !filesAsync.hasError) || !viewAsync.hasValue;
    final importing = ref.watch(myFilesImportProvider.select((s) => s.running));
    final colors = BhcColors.of(context);
    final fileDrop = ref.watch(platformServicesProvider).fileDrop;
    // The list is a table at desktop widths (the sidebar's), as in artboard 04.
    final window = MediaQuery.sizeOf(context);
    final table = WindowSizeClass.of(
      window.width,
      height: window.height,
    ).fitsSidebar;
    final header = ScreenHeader(
      title: l10n.myFilesTitle,
      titleKey: const ValueKey('my-files-title'),
      subtitle: files.isEmpty
          ? null
          : l10n.myFilesCountSize(files.length, formatBytes(bytes, locale)),
      subtitleKey: const ValueKey('my-files-summary'),
    );
    final notifier = ref.read(myFilesViewProvider.notifier);
    // S9: the files the automatic deletion takes within a week. Those that
    // enter the list now get their warning recorded, so what is shown is what
    // the deletion later honours.
    final review = ref.watch(autoDeleteReviewProvider);
    // A file that left the list loses its mark at once (a new window starts
    // if it comes back); one that entered gets its mark.
    if (review.newWarned.isNotEmpty || review.dropWarned.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(
          ref
              .read(myFilesAutoDeleteProvider)
              .updateWarnings(left: review.dropWarned),
        ),
      );
    }
    // The one place open groups that no longer exist are forgotten, whatever
    // the list holds (also none): a group that comes back later starts
    // collapsed. Waits for both the files and their states, or a status group
    // would look gone while the states load.
    final statesAsync = ref.watch(episodeStatesProvider(localFilesFeedUrl));
    if (filesAsync.hasValue && statesAsync.hasValue && viewAsync.hasValue) {
      final present = localFileGroupKeys(files, states);
      final stored = view.expanded;
      if (stored.entries.any(
        (e) => !e.value.every((k) => (present[e.key] ?? const {}).contains(k)),
      )) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(notifier.retainGroups(present)),
        );
      }
    }
    return _OnScreen(
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              table ? header : ReadableWidth(child: header),
              Expanded(
                child: loading
                    ? const CollectionLoading()
                    : ReadableInset(
                        builder: (context, readable) => ListView(
                          padding: (table ? EdgeInsets.zero : readable)
                              .copyWith(bottom: BhcSpacing.xl),
                          children: [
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
                                            .read(
                                              myFilesImportProvider.notifier,
                                            )
                                            .pickAndImport(),
                                      ),
                                icon: const Icon(Icons.add),
                                label: Text(l10n.myFilesAddAudio),
                              ),
                            ),
                            if (fileDrop) const MyFilesDropZone(),
                            if (files.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  BhcSpacing.edge,
                                  BhcSpacing.sm,
                                  BhcSpacing.edge,
                                  0,
                                ),
                                child: Text(
                                  l10n.myFilesFormats(
                                    localFileCommonFormatsText(),
                                  ),
                                  key: const ValueKey('my-files-formats'),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: colors.muted),
                                ),
                              ),
                            const MyFilesImportCard(),
                            if (files.isEmpty)
                              const MyFilesEmpty()
                            else ...[
                              MyFilesControls(
                                view: view,
                                onSort: notifier.setSort,
                                onGroup: notifier.setGroup,
                              ),
                              // S9: above any grouping (S10, S12), never a
                              // group; in the table too, as a card above it.
                              if (review.soon.isNotEmpty)
                                MyFilesSoonSection(
                                  entries: review.soon,
                                  states: states,
                                ),
                              if (table)
                                const MyFilesTableHeader(
                                  key: ValueKey('my-files-table'),
                                ),
                              ..._list(
                                context,
                                ref,
                                files,
                                states,
                                view,
                                table,
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The rows: in one list, or under a collapsible header per group.
  List<Widget> _list(
    BuildContext context,
    WidgetRef ref,
    List<LocalFile> files,
    Map<String, EpisodeState> states,
    MyFilesView view,
    bool table,
  ) {
    Widget row(LocalFile f) => table
        ? MyFileTableRow(file: f, state: states[f.id])
        : MyFileRow(file: f, state: states[f.id]);
    if (view.group == LocalFileGroupBy.none) {
      return [for (final f in sortLocalFiles(files, states, view.sort)) row(f)];
    }
    final l10n = AppLocalizations.of(context);
    final notifier = ref.read(myFilesViewProvider.notifier);
    final mode = view.group;
    final groups = groupLocalFiles(files, states, mode, view.sort);
    return [
      for (final g in groups) ...[
        MyFilesGroupHeader(
          key: ValueKey('my-files-group-${mode.name}-${g.key}'),
          title: myFilesGroupTitle(l10n, mode, g),
          count: g.files.length,
          expanded: view.isExpanded(mode, g.key),
          onToggle: () => unawaited(
            notifier.setExpanded(mode, g.key, !view.isExpanded(mode, g.key)),
          ),
        ),
        if (view.isExpanded(mode, g.key)) ...[for (final f in g.files) row(f)],
      ],
    ];
  }
}

/// Tells [myFilesPresenceProvider] whether this screen is on screen: its tab
/// is the selected one and it is the top route of that tab.
class _OnScreen extends ConsumerStatefulWidget {
  const _OnScreen({required this.child});

  final Widget child;

  @override
  ConsumerState<_OnScreen> createState() => _OnScreenState();
}

class _OnScreenState extends ConsumerState<_OnScreen> {
  late final MyFilesPresence _presence = ref.read(myFilesPresenceProvider);

  @override
  void dispose() {
    _presence.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Both lookups subscribe: a tab switch or a route pushed over this screen
    // rebuilds it.
    _presence.set(
      this,
      visible:
          TickerMode.valuesOf(context).enabled &&
          (ModalRoute.of(context)?.isCurrent ?? true),
    );
    return widget.child;
  }
}
