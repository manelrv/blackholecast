import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/file_drop.dart';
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

  @override
  ConsumerState<FileDropAutomation> createState() => _FileDropAutomationState();
}

class _FileDropAutomationState extends ConsumerState<FileDropAutomation> {
  late final FileDropSource _source = ref.read(fileDropSourceProvider);
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _source.listen(onHover: _onHover, onDrop: _onDrop, onEarly: _onEarly);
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
    // Each import item settles its own delivery, by its token.
    final tokens = <PickedAudio, int>{};
    final items = <PickedAudio>[];
    for (final file in files) {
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
    if (!_opening && !ref.read(myFilesPresenceProvider).visible) {
      _opening = true;
      _openMyFiles();
    }
  }

  /// Opens My files once (`_opening` holds further drops back until it is on
  /// screen), so one Back leaves it. A dialog that is open stays: the screen
  /// goes on the Library underneath it.
  void _openMyFiles() {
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
  Widget build(BuildContext context) => widget.child;
}

String _baseName(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i < 0 ? path : path.substring(i + 1);
}
