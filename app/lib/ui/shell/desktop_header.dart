import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/desktop_commands.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'key_chips.dart';

/// The minimize, maximize (restore while maximized) and close buttons of the
/// Linux header bar (client-side decorations), 44 dp each. The window is the
/// [desktopWindowProvider]'s; nothing shows without one.
class WindowButtons extends ConsumerWidget {
  const WindowButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = ref.watch(desktopWindowProvider);
    if (window == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('window-minimize'),
          tooltip: l10n.windowMinimize,
          onPressed: () => unawaited(window.minimize()),
          icon: const Icon(Icons.minimize),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: window.maximized,
          builder: (context, maximized, _) => IconButton(
            key: const ValueKey('window-maximize'),
            tooltip: maximized ? l10n.windowRestore : l10n.windowMaximize,
            onPressed: () => unawaited(window.toggleMaximize()),
            icon: Icon(maximized ? Icons.filter_none : Icons.crop_square),
          ),
        ),
        IconButton(
          key: const ValueKey('window-close'),
          tooltip: l10n.windowClose,
          onPressed: () => unawaited(window.close()),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}

/// The ☰ button of the Linux header bar and its main menu: a short flat list
/// of the actions, each with its shortcut, with 40 dp rows (a desktop pointer
/// exception, see `design/system.md`). F10 opens it too.
class AppMenuButton extends ConsumerStatefulWidget {
  const AppMenuButton({super.key});

  @override
  ConsumerState<AppMenuButton> createState() => _AppMenuButtonState();
}

class _AppMenuButtonState extends ConsumerState<AppMenuButton> {
  final _controller = MenuController();

  /// Groups of the menu, in order; a rule separates them.
  static const _groups = [
    [DesktopCommand.palette, DesktopCommand.find],
    [
      DesktopCommand.playPause,
      DesktopCommand.next,
      DesktopCommand.restart,
      DesktopCommand.playerOnly,
      DesktopCommand.keepOnTop,
      DesktopCommand.fullScreen,
    ],
    [DesktopCommand.importOpml, DesktopCommand.exportOpml],
    [DesktopCommand.settings, DesktopCommand.shortcuts, DesktopCommand.about],
    [DesktopCommand.quit],
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    ref.listen(appMenuRequestProvider, (_, _) => _controller.open());
    // The rows' state follows these.
    ref.watch(playbackStateProvider.select((s) => s.value?.episode != null));
    ref.watch(queueProvider);
    final supported = ref.watch(keepOnTopSupportedProvider).value ?? true;
    final onTop = ref.watch(keepOnTopProvider);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final muted = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: colors.muted);

    Widget item(DesktopCommand command) {
      final activator = command.activator;
      return MenuItemButton(
        key: ValueKey('app-menu-${command.name}'),
        style: MenuItemButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size(280, desktopRowHeight),
          maximumSize: const Size(double.infinity, desktopRowHeight),
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.lg),
        ),
        leadingIcon: command == DesktopCommand.keepOnTop && onTop && supported
            ? const Icon(Icons.check, size: 18)
            : null,
        trailingIcon: command == DesktopCommand.keepOnTop && !supported
            ? Text(l10n.keepOnTopUnavailableShort, style: muted)
            : activator == null
            ? null
            : KeyChips(keys: shortcutChips(l10n, activator)),
        onPressed: desktopCommandEnabled(ref, command)
            ? () => unawaited(runDesktopCommand(context, ref, command))
            : null,
        child: Text(desktopCommandLabel(l10n, command, settings)),
      );
    }

    return MenuAnchor(
      controller: _controller,
      menuChildren: [
        for (var i = 0; i < _groups.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          for (final command in _groups[i]) item(command),
        ],
      ],
      builder: (context, controller, _) => IconButton(
        key: const ValueKey('top-bar-menu'),
        tooltip: '${l10n.menuMainMenu} (F10)',
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.menu),
      ),
    );
  }
}
