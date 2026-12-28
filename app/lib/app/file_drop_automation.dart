import 'dart:async';

import 'package:material_ui/material_ui.dart' show ScaffoldMessenger, SnackBar;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/desktop_open.dart';
import '../domain/file_drop.dart';
import '../domain/local_file_picker.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/my_files.dart';
import '../state/providers.dart';
import '../ui/my_files/open_my_files.dart';
import 'opml_open_automation.dart';

/// Imports the files dropped on the window into My files (T6, S2), wherever
/// in the window they are dropped, through the same controller as "Add
/// audio": progress, the result notice, and the refusal of a file that is not
/// an accepted format, naming its extension. My files is shown so the user
/// sees it (unless it is already on screen). On macOS `.opml` and `.zip` files
/// do not come here: native hands them to `OpmlOpenAutomation`. On Windows and
/// Linux they do come here, as paths, and [planDesktopDrop] sends one of them
/// to the same flow as an opened file. Sits beside it, around the shell.
class FileDropAutomation extends ConsumerStatefulWidget {
  const FileDropAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<FileDropAutomation> createState() => _FileDropAutomationState();
}

class _FileDropAutomationState extends ConsumerState<FileDropAutomation> {
  late final FileDropSource _source = ref.read(fileDropSourceProvider);

  @override
  void initState() {
    super.initState();
    _source.listen(
      onHover: _onHover,
      onDrop: _onDrop,
      onEarly: _onEarly,
      onIssue: _onIssue,
    );
  }

  void _onHover(bool over) {
    if (!mounted) return;
    ref.read(myFilesDropHoverProvider.notifier).set(over);
  }

  /// Drops that waited for Dart arrive while the app is starting, maybe
  /// before the shell has had its first frame (a provider cannot change while
  /// the tree builds, and a request to open a screen before the shell listens
  /// is lost). They are handled after the frame that builds the shell: its
  /// navigators exist then. One call carries all of them, so My files opens
  /// once.
  void _onEarly(List<DroppedFile> files) {
    SchedulerBinding.instance.addPostFrameCallback((_) => _onDrop(files));
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// What native could not hand over, or refused, is said in a snackbar after
  /// the frame (it may arrive before the first one): a drop never ends in
  /// nothing happening.
  void _onIssue(DropIssue issue, int count) {
    _say(
      (l10n) => switch (issue) {
        DropIssue.unreadable => l10n.dropUnreadable(count),
        DropIssue.tooMany => l10n.dropTooMany(maxDesktopDropFiles),
      },
    );
  }

  void _say(String Function(AppLocalizations l10n) message) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message(AppLocalizations.of(context)))),
      );
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _onDrop(List<DroppedFile> files) {
    final source = _source;
    if (!mounted) {
      // Never imported: give the files back.
      for (final file in files) {
        source.release(file.token);
      }
      return;
    }
    _onHover(false);
    if (files.isEmpty) return;
    // Windows and Linux hand over plain paths of whatever was dropped: a drop
    // over the limit is refused whole, and what is not a regular file (a
    // folder, a device) is given back before anything is imported or read.
    // macOS native has already sorted its drops.
    if (ref.read(platformServicesProvider).launchArguments) {
      if (files.length > maxDesktopDropFiles) {
        for (final file in files) {
          source.release(file.token);
        }
        _onIssue(DropIssue.tooMany, files.length);
        return;
      }
      unawaited(_screenThenRoute(files));
      return;
    }
    _route(files);
  }

  Future<void> _screenThenRoute(List<DroppedFile> files) async {
    final source = _source;
    final isFile = ref.read(regularFileCheckProvider);
    final regular = <DroppedFile>[];
    var skipped = 0;
    for (final file in files) {
      if (await isFile(file.path)) {
        regular.add(file);
      } else {
        skipped++;
        source.release(file.token);
      }
    }
    if (skipped > 0 && mounted) _onIssue(DropIssue.unreadable, skipped);
    if (!mounted) {
      for (final file in regular) {
        source.release(file.token);
      }
      return;
    }
    if (regular.isNotEmpty) _route(regular);
  }

  void _route(List<DroppedFile> files) {
    final source = _source;
    final plan = planDesktopDrop(files);
    if (plan.refused) {
      for (final file in files) {
        source.release(file.token);
      }
      _say((l10n) => l10n.dropSeveralArchives);
      return;
    }
    final archive = plan.archive;
    if (archive != null) unawaited(_openArchive(archive));
    if (plan.others.isEmpty) return;
    // Each import item settles its own delivery, by its token.
    final tokens = <PickedAudio, int>{};
    final items = <PickedAudio>[];
    for (final file in plan.others) {
      final item = PickedAudio(path: file.path, name: _baseName(file.path));
      tokens[item] = file.token;
      items.add(item);
    }
    unawaited(
      ref
          .read(myFilesImportProvider.notifier)
          .importFiles(
            items,
            onSettled: (item) => source.release(tokens[item]!),
          ),
    );
    openMyFilesOnce(ref, keepOverlays: true);
  }

  /// The `.opml` or `.zip` of a drop, read here and opened like a file the
  /// user opened with the app. Reading never throws: a file that cannot be
  /// read arrives as the failure the flow shows.
  Future<void> _openArchive(DroppedFile archive) async {
    final source = _source;
    final file = await ref.read(openedFileReaderProvider)(archive.path);
    source.release(archive.token);
    if (!mounted) return;
    openIncomingFile(context, ref, file);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String _baseName(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i < 0 ? path : path.substring(i + 1);
}
