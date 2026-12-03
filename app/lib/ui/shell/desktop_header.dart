import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/desktop_commands.dart';
import '../../domain/desktop_window.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'key_chips.dart';

/// The minimize, maximize (restore while maximized) and close buttons of the
/// header bar (client-side decorations): 44 dp icon buttons on Linux, Windows
/// caption buttons (46 x 32 dp, square hover areas, red close) on Windows. The
/// window is the [desktopWindowProvider]'s; nothing shows without one.
class WindowButtons extends ConsumerWidget {
  const WindowButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = ref.watch(desktopWindowProvider);
    if (window == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    if (Theme.of(context).platform == TargetPlatform.windows) {
      return _WindowsCaptionButtons(window: window, l10n: l10n);
    }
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

/// Width and height of a Windows 11 caption button, in dp.
const _captionButtonSize = Size(46, 32);

/// The fill of the close button under the pointer (Windows' own red).
const _closeHoverFill = Color(0xFFC42B1C);

/// The Windows caption buttons: flush with the top right corner of the window,
/// as the system draws them.
class _WindowsCaptionButtons extends StatelessWidget {
  const _WindowsCaptionButtons({required this.window, required this.l10n});

  final DesktopWindow window;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CaptionButton(
            key: const ValueKey('window-minimize'),
            tooltip: l10n.windowMinimize,
            glyph: _CaptionGlyph.minimize,
            onPressed: () => unawaited(window.minimize()),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: window.maximized,
            builder: (context, maximized, _) => _CaptionButton(
              key: const ValueKey('window-maximize'),
              tooltip: maximized ? l10n.windowRestore : l10n.windowMaximize,
              glyph: maximized ? _CaptionGlyph.restore : _CaptionGlyph.maximize,
              onPressed: () => unawaited(window.toggleMaximize()),
            ),
          ),
          _CaptionButton(
            key: const ValueKey('window-close'),
            tooltip: l10n.windowClose,
            glyph: _CaptionGlyph.close,
            closeButton: true,
            onPressed: () => unawaited(window.close()),
          ),
        ],
      ),
    );
  }
}

enum _CaptionGlyph { minimize, maximize, restore, close }

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    super.key,
    required this.tooltip,
    required this.glyph,
    required this.onPressed,
    this.closeButton = false,
  });

  final String tooltip;
  final _CaptionGlyph glyph;
  final VoidCallback onPressed;
  final bool closeButton;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final red = widget.closeButton && _hover;
    final fill = red
        ? _closeHoverFill
        : _hover
        ? colors.text.withValues(alpha: 0.1)
        : Colors.transparent;
    final ink = red ? Colors.white : colors.text;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        excludeSemantics: true,
        onTap: widget.onPressed,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: SizedBox.fromSize(
              size: _captionButtonSize,
              child: ColoredBox(
                color: fill,
                child: CustomPaint(
                  painter: _CaptionGlyphPainter(widget.glyph, ink),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The 10 x 10 dp glyphs of Windows 11's caption buttons, 1 dp strokes.
class _CaptionGlyphPainter extends CustomPainter {
  const _CaptionGlyphPainter(this.glyph, this.color);

  final _CaptionGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final o = Offset((size.width - 10) / 2, (size.height - 10) / 2);
    Rect box(double left, double top, double side) =>
        Rect.fromLTWH(o.dx + left + 0.5, o.dy + top + 0.5, side, side);
    switch (glyph) {
      case _CaptionGlyph.minimize:
        canvas.drawLine(
          Offset(o.dx, o.dy + 5.5),
          Offset(o.dx + 10, o.dy + 5.5),
          paint,
        );
      case _CaptionGlyph.maximize:
        canvas.drawRect(box(0, 0, 9), paint);
      case _CaptionGlyph.restore:
        // The window behind, then the one in front.
        canvas.drawPath(
          Path()
            ..moveTo(o.dx + 2.5, o.dy + 2.5)
            ..lineTo(o.dx + 2.5, o.dy + 0.5)
            ..lineTo(o.dx + 9.5, o.dy + 0.5)
            ..lineTo(o.dx + 9.5, o.dy + 7.5)
            ..lineTo(o.dx + 7.5, o.dy + 7.5),
          paint,
        );
        canvas.drawRect(box(0, 2, 7), paint);
      case _CaptionGlyph.close:
        canvas.drawLine(
          Offset(o.dx, o.dy),
          Offset(o.dx + 10, o.dy + 10),
          paint,
        );
        canvas.drawLine(
          Offset(o.dx + 10, o.dy),
          Offset(o.dx, o.dy + 10),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_CaptionGlyphPainter old) =>
      old.glyph != glyph || old.color != color;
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
