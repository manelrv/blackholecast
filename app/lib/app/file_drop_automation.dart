import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/local_file_picker.dart';
import '../state/my_files.dart';
import '../state/providers.dart';
import '../ui/my_files/my_files_screen.dart';
import '../ui/shell/shell_open.dart';

/// Imports the files dropped on the window into My files (T6, S2), wherever
/// in the window they are dropped, through the same controller as "Add
/// audio": progress, the result notice, and the refusal of a file that is not
/// an accepted format, naming its extension. My files is shown so the user
/// sees it (unless it is already on screen). `.opml` and `.zip` files do not come here:
/// `OpmlOpenAutomation` has them. Sits beside it, around the shell.
class FileDropAutomation extends ConsumerStatefulWidget {
  const FileDropAutomation({super.key, required this.child});

  final Widget child;

  /// How long the app is given to settle before My files opens for drops
  /// that were waiting for it (a launch by dropping files on the icon).
  static const startDelay = Duration(milliseconds: 500);

  @override
  ConsumerState<FileDropAutomation> createState() => _FileDropAutomationState();
}

class _FileDropAutomationState extends ConsumerState<FileDropAutomation> {
  bool _opening = false;
  Timer? _openTimer;

  @override
  void initState() {
    super.initState();
    ref
        .read(fileDropSourceProvider)
        .listen(
          onHover: _onHover,
          onDrop: _onDrop,
          onEarly: (paths) => _onDrop(paths, early: true),
        );
  }

  void _onHover(bool over) {
    if (!mounted) return;
    ref.read(myFilesDropHoverProvider.notifier).set(over);
  }

  void _onDrop(List<String> paths, {bool early = false}) {
    if (!mounted) return;
    _onHover(false);
    if (paths.isEmpty) return;
    final source = ref.read(fileDropSourceProvider);
    unawaited(
      ref.read(myFilesImportProvider.notifier).importFiles([
        for (final path in paths)
          PickedAudio(path: path, name: _baseName(path)),
      ], onSettled: (file) => source.release(file.path!)),
    );
    if (!_opening && !ref.read(myFilesPresenceProvider).visible) {
      _opening = true;
      // Drops that waited for the app to start: let it settle first. Others
      // open at once.
      if (early) {
        _openTimer = Timer(FileDropAutomation.startDelay, _openMyFiles);
      } else {
        _openMyFiles();
      }
    }
  }

  /// Opens My files once (`_opening` holds further drops back until it is on
  /// screen), so one Back leaves it. A dialog that is open stays: the screen
  /// goes on the Library underneath it.
  void _openMyFiles() {
    _openTimer = null;
    if (!mounted) return;
    ref
        .read(shellOpenProvider.notifier)
        .open(
          ShellOpenTab.library,
          (_) => const MyFilesScreen(),
          keepOverlays: true,
        );
    // The push happens after this frame and the screen reports itself on
    // screen after the next one; a drop in between must not open another.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _opening = false);
      SchedulerBinding.instance.ensureVisualUpdate();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _openTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String _baseName(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i < 0 ? path : path.substring(i + 1);
}
