import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/sleep_timer.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Opens the sleep timer sheet: the minute options, end of episode and, while
/// a timer is set, cancel.
Future<void> showSleepTimerSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const SleepTimerSheet(),
    );

class SleepTimerSheet extends ConsumerWidget {
  const SleepTimerSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final timer = ref.read(sleepTimerProvider);
    final active =
        (ref.watch(sleepTimerStateProvider).value ?? timer.state)
            is! SleepTimerOff;
    void choose(void Function() action) {
      action();
      Navigator.of(context).pop();
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.playerSleepTimer,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (active)
              ListTile(
                leading: const Icon(Icons.timer_off_outlined),
                title: Text(l10n.sleepTimerCancel),
                onTap: () => choose(timer.cancel),
              ),
            for (final minutes in sleepTimerMinutes)
              ListTile(
                title: Text(l10n.durationMinutes(minutes)),
                onTap: () =>
                    choose(() => timer.start(Duration(minutes: minutes))),
              ),
            // A station never ends.
            if (!(ref.watch(playbackStructureProvider).live))
              ListTile(
                title: Text(l10n.sleepTimerEndOfEpisode),
                onTap: () => choose(timer.startAtEndOfEpisode),
              ),
          ],
        ),
      ),
    );
  }
}
