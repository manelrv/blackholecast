import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/desktop_commands.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'key_chips.dart';

/// The keyboard shortcuts sheet (Ctrl+F1, ☰ › Keyboard shortcuts): every
/// shortcut of the Linux desktop by group, with its keys as chips.
Future<void> showShortcutsSheet(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const ShortcutsSheet());

class ShortcutsSheet extends ConsumerWidget {
  const ShortcutsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final groups = {
      DesktopCommandGroup.playback: l10n.menuPlayback,
      DesktopCommandGroup.goTo: l10n.paletteGroupGo,
      DesktopCommandGroup.view: l10n.menuWindow,
    };
    return Dialog(
      child: ConstrainedBox(
        key: const ValueKey('shortcuts-sheet'),
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(BhcSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.menuShortcuts, style: theme.textTheme.titleLarge),
              for (final entry in desktopSheetCommands.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(
                    top: BhcSpacing.lg,
                    bottom: BhcSpacing.xs,
                  ),
                  child: Text(
                    groups[entry.key]!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ),
                for (final command in entry.value)
                  SizedBox(
                    height: desktopRowHeight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            desktopCommandLabel(l10n, command, settings),
                          ),
                        ),
                        KeyChips(keys: shortcutChips(l10n, command.activator!)),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: BhcSpacing.md),
              Text(
                l10n.shortcutsTypingNote,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
