import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/whats_new.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/whats_new.dart';
import '../shell/window_size.dart';

/// Width of the what's-new dialog on tablet and desktop layouts.
const whatsNewDialogWidth = 440.0;

/// Start-up check (S2 of `odd/tasks/announcements.md`): decides with
/// [decideWhatsNew], records the build, and shows the notes once after the
/// first frame, when that is the decision. [context] is the shell's.
/// [existingInstall] is read by the caller before the welcome runs (the
/// welcome flag was already set), so a first install is not mistaken for an
/// update on its second launch. With [deferShow] (the welcome is on screen)
/// a `show` waits for the next launch and records nothing. The build is
/// recorded once the sheet is closed.
Future<void> checkWhatsNew(
  BuildContext context,
  WidgetRef ref, {
  required bool existingInstall,
  bool deferShow = false,
}) async {
  final repository = ref.read(whatsNewRepositoryProvider);
  final build = ref.read(appBuildProvider);
  final last = await repository.lastBuild();
  if (last != null && build <= last) return;
  final notes = last == null && !existingInstall
      ? null
      : await ref.read(whatsNewNotesLoaderProvider)(build);
  switch (decideWhatsNew(
    lastBuild: last,
    build: build,
    hasNotes: notes != null,
    existingInstall: existingInstall,
  )) {
    case WhatsNewDecision.nothing:
      return;
    case WhatsNewDecision.record:
      await repository.record(build);
    case WhatsNewDecision.show:
      if (deferShow) return;
      await _afterFirstFrame();
      if (!context.mounted) return;
      await showWhatsNew(context, notes!);
      await repository.record(build);
  }
}

Future<void> _afterFirstFrame() {
  final frame = Completer<void>();
  SchedulerBinding.instance.addPostFrameCallback((_) => frame.complete());
  SchedulerBinding.instance.ensureVisualUpdate();
  return frame.future;
}

/// Shows [notes]: a modal bottom sheet in the compact size class, a dialog of
/// [whatsNewDialogWidth] from medium up.
Future<void> showWhatsNew(BuildContext context, WhatsNewNotes notes) {
  final size = MediaQuery.sizeOf(context);
  final wide =
      WindowSizeClass.of(size.width, height: size.height) !=
      WindowSizeClass.compact;
  if (wide) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: whatsNewDialogWidth),
          child: WhatsNewContent(notes: notes),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => WhatsNewContent(notes: notes),
  );
}

/// Title, the build's lines for the app's language and the close button.
class WhatsNewContent extends StatelessWidget {
  const WhatsNewContent({super.key, required this.notes});

  final WhatsNewNotes notes;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lines = notes.linesFor(Localizations.localeOf(context).languageCode);
    return SafeArea(
      child: Padding(
        key: const ValueKey('whats-new'),
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.whatsNewTitle,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const ExcludeSemantics(child: Text('•  ')),
                            Expanded(child: Text(line)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.whatsNewDone),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
