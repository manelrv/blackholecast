import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/desktop_commands.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'key_chips.dart';

/// Widest the palette grows.
const double commandPaletteMaxWidth = 560;

/// Opens the action palette (Ctrl+K, ☰ › Actions…, Cmd+K on macOS) over the shell and runs
/// the action the listener picks, once the palette is closed.
Future<void> showCommandPalette(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final settings =
      ref.read(playbackSettingsProvider).value ?? const PlaybackSettings();
  final commands = [
    for (final command in desktopPaletteCommandsFor(
      mac: ref.read(platformServicesProvider).menuBar,
    ))
      if (desktopCommandEnabled(ref, command)) command,
  ];
  final picked = await showDialog<DesktopCommand>(
    context: context,
    builder: (_) => CommandPalette(
      commands: commands,
      label: (command) => desktopCommandLabel(l10n, command, settings),
    ),
  );
  if (picked != null && context.mounted) {
    await runDesktopCommand(context, ref, picked);
  }
}

/// The palette's icon: ⌘ where the Mac's Command key exists (the macOS app),
/// a neutral one elsewhere (Linux).
class CommandPaletteIcon extends ConsumerWidget {
  const CommandPaletteIcon({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mac = ref.watch(platformServicesProvider.select((s) => s.menuBar));
    return Icon(mac ? Icons.keyboard_command_key : Icons.bolt_outlined);
  }
}

/// The action palette: a field that filters the [commands] by name, grouped
/// (Playback, Go to, View and settings) with each shortcut as chips on the
/// right. ↑ ↓ move the highlight, Enter pops the highlighted command, Esc
/// closes.
class CommandPalette extends ConsumerStatefulWidget {
  const CommandPalette({
    super.key,
    required this.commands,
    required this.label,
  });

  final List<DesktopCommand> commands;
  final String Function(DesktopCommand) label;

  @override
  ConsumerState<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends ConsumerState<CommandPalette> {
  final _controller = TextEditingController();
  int _highlight = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<DesktopCommand> get _shown =>
      filterCommands(widget.commands, _controller.text, widget.label);

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final last = _shown.length - 1;
    if (key == LogicalKeyboardKey.arrowDown) {
      setState(
        () => _highlight = (_highlight + 1).clamp(0, last < 0 ? 0 : last),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _highlight = (_highlight - 1).clamp(0, last < 0 ? 0 : last),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _submit() {
    final shown = _shown;
    if (shown.isEmpty) return;
    Navigator.of(context).pop(shown[_highlight.clamp(0, shown.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final shown = _shown;
    final mac = ref.watch(platformServicesProvider.select((s) => s.menuBar));
    final group = {
      DesktopCommandGroup.playback: l10n.menuPlayback,
      DesktopCommandGroup.goTo: l10n.paletteGroupGo,
      DesktopCommandGroup.view: l10n.paletteGroupView,
    };
    final rows = <Widget>[];
    DesktopCommandGroup? current;
    for (var i = 0; i < shown.length; i++) {
      final command = shown[i];
      if (command.group != current) {
        current = command.group;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(
              BhcSpacing.lg,
              BhcSpacing.md,
              BhcSpacing.lg,
              BhcSpacing.xs,
            ),
            child: Text(
              group[current]!,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
          ),
        );
      }
      final activator = commandActivator(command, mac: mac);
      rows.add(
        InkWell(
          key: ValueKey('palette-${command.name}'),
          onTap: () => Navigator.of(context).pop(command),
          child: Container(
            height: desktopRowHeight,
            color: i == _highlight ? colors.raised : null,
            padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.lg),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label(command),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (activator != null)
                  KeyChips(keys: shortcutChips(l10n, activator)),
              ],
            ),
          ),
        ),
      );
    }
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(
        BhcSpacing.md,
        72,
        BhcSpacing.md,
        BhcSpacing.md,
      ),
      child: ConstrainedBox(
        key: const ValueKey('command-palette'),
        constraints: const BoxConstraints(maxWidth: commandPaletteMaxWidth),
        child: Focus(
          onKeyEvent: _key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(BhcSpacing.md),
                child: TextField(
                  key: const ValueKey('palette-field'),
                  controller: _controller,
                  autofocus: true,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _highlight = 0),
                  decoration: InputDecoration(
                    hintText: l10n.paletteHint,
                    prefixIcon: const CommandPaletteIcon(),
                    suffixIcon: const Padding(
                      padding: EdgeInsets.all(BhcSpacing.md),
                      child: KeyChips(keys: ['Esc']),
                    ),
                  ),
                ),
              ),
              Flexible(
                child: shown.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(BhcSpacing.xl),
                        child: Text(
                          l10n.paletteEmpty,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      )
                    : ListView(shrinkWrap: true, children: rows),
              ),
              Padding(
                padding: const EdgeInsets.all(BhcSpacing.md),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (final (keys, text) in [
                      (['↑', '↓'], l10n.paletteFooterMove),
                      ([l10n.keyEnter], l10n.paletteFooterChoose),
                      (['Esc'], l10n.paletteFooterClose),
                    ])
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: BhcSpacing.lg,
                        ),
                        child: Row(
                          children: [
                            KeyChips(keys: keys),
                            const SizedBox(width: BhcSpacing.xs),
                            Text(
                              text,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
