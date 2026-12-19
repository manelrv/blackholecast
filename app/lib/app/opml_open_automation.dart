import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/opml_files.dart';
import '../state/providers.dart';
import '../ui/my_files/incoming_audio.dart';
import '../ui/opml/opml_flows.dart';
import '../ui/settings/data_import_flow.dart';

/// Opens the OPML import preview for every `.opml` file the user opens with
/// the app from outside (Files, Finder, a file manager, dropped on the macOS
/// window), the audio files opened or shared to My files (T5), and the data import for a dropped `.zip`: the ones that
/// arrived before the app was ready (a cold start) and the ones that arrive
/// while it runs. Sits under the navigator (around the home screen), and acts
/// after a frame so the screen exists whenever the file arrives.
class OpmlOpenAutomation extends ConsumerStatefulWidget {
  const OpmlOpenAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OpmlOpenAutomation> createState() => _OpmlOpenAutomationState();
}

class _OpmlOpenAutomationState extends ConsumerState<OpmlOpenAutomation> {
  @override
  void initState() {
    super.initState();
    ref.read(incomingOpmlSourceProvider).listen(_onFile);
  }

  void _onFile(OpenedOpmlFile file) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // A data export ZIP (dropped on the macOS window) starts the data
      // import; anything else is an OPML file, as opened from Finder.
      if (file.audio) {
        // Audio opened or shared (T5): into My files.
        openIncomingAudio(context, ref, file);
      } else if (file.fileName.toLowerCase().endsWith('.zip')) {
        importDroppedArchive(context, ref, file);
      } else {
        openOpenedOpmlFile(context, ref, file);
      }
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
