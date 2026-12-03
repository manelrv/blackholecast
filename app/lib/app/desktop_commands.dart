import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/episode_player.dart';
import '../domain/playback_settings.dart';
import '../domain/shortcuts.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/providers.dart';
import '../ui/shell/command_palette.dart';
import '../ui/shell/shortcuts_sheet.dart';
import 'app_info.dart';
import 'desktop_menu_bar.dart';

/// The groups of the action palette and the shortcuts sheet.
enum DesktopCommandGroup { playback, goTo, view }

/// An action of the Linux desktop (S4 of `odd/tasks/desktop-windows-linux.md`):
/// what the Ctrl shortcuts, the ☰ menu and the Ctrl+K palette run. The macOS
/// menu bar keeps its own items.
///
/// Navigation goes through [ShortcutDispatcher] (the shell runs it) and
/// playback through the same player and queue the on-screen controls use.
enum DesktopCommand {
  playPause(
    DesktopCommandGroup.playback,
    SingleActivator(LogicalKeyboardKey.space),
    editing: true,
  ),
  skipBack(
    DesktopCommandGroup.playback,
    SingleActivator(LogicalKeyboardKey.arrowLeft),
    editing: true,
  ),
  skipForward(
    DesktopCommandGroup.playback,
    SingleActivator(LogicalKeyboardKey.arrowRight),
    editing: true,
  ),
  restart(
    DesktopCommandGroup.playback,
    SingleActivator(LogicalKeyboardKey.arrowLeft, control: true),
    editing: true,
  ),
  next(
    DesktopCommandGroup.playback,
    SingleActivator(LogicalKeyboardKey.arrowRight, control: true),
    editing: true,
  ),
  home(
    DesktopCommandGroup.goTo,
    SingleActivator(LogicalKeyboardKey.digit1, control: true),
  ),
  library(
    DesktopCommandGroup.goTo,
    SingleActivator(LogicalKeyboardKey.digit2, control: true),
  ),
  upNext(
    DesktopCommandGroup.goTo,
    SingleActivator(LogicalKeyboardKey.digit3, control: true),
  ),
  search(
    DesktopCommandGroup.goTo,
    SingleActivator(LogicalKeyboardKey.digit4, control: true),
  ),
  you(
    DesktopCommandGroup.goTo,
    SingleActivator(LogicalKeyboardKey.digit5, control: true),
  ),
  find(
    DesktopCommandGroup.view,
    SingleActivator(LogicalKeyboardKey.keyF, control: true),
  ),
  palette(
    DesktopCommandGroup.view,
    SingleActivator(LogicalKeyboardKey.keyK, control: true),
  ),
  menu(DesktopCommandGroup.view, SingleActivator(LogicalKeyboardKey.f10)),
  playerOnly(
    DesktopCommandGroup.view,
    SingleActivator(LogicalKeyboardKey.keyM, control: true, shift: true),
  ),
  keepOnTop(DesktopCommandGroup.view, null),
  fullScreen(DesktopCommandGroup.view, SingleActivator(LogicalKeyboardKey.f11)),
  importOpml(DesktopCommandGroup.view, null),
  exportOpml(DesktopCommandGroup.view, null),
  settings(
    DesktopCommandGroup.view,
    SingleActivator(LogicalKeyboardKey.comma, control: true),
  ),
  shortcuts(
    DesktopCommandGroup.view,
    SingleActivator(LogicalKeyboardKey.f1, control: true),
  ),
  about(DesktopCommandGroup.view, null),
  quit(
    DesktopCommandGroup.view,
    SingleActivator(LogicalKeyboardKey.keyQ, control: true),
  );

  const DesktopCommand(this.group, this.activator, {this.editing = false});

  final DesktopCommandGroup group;

  /// The shortcut, null when the action has none.
  final SingleActivator? activator;

  /// The shortcut shares its keys with text editing (Space, the arrows): it
  /// does nothing while a text field has the keyboard focus.
  final bool editing;
}

/// What the action palette lists, in order (the palette and the ☰ menu
/// themselves are not in it).
const desktopPaletteCommands = [
  DesktopCommand.playPause,
  DesktopCommand.skipBack,
  DesktopCommand.skipForward,
  DesktopCommand.restart,
  DesktopCommand.next,
  DesktopCommand.home,
  DesktopCommand.library,
  DesktopCommand.upNext,
  DesktopCommand.search,
  DesktopCommand.you,
  DesktopCommand.find,
  DesktopCommand.playerOnly,
  DesktopCommand.keepOnTop,
  DesktopCommand.fullScreen,
  DesktopCommand.settings,
  DesktopCommand.importOpml,
  DesktopCommand.exportOpml,
  DesktopCommand.shortcuts,
  DesktopCommand.about,
  DesktopCommand.quit,
];

/// What the palette lists on macOS: the Linux list without what the Mac does
/// elsewhere. Keep on top is the mini window's pin, Full screen and Quit are
/// the native Window and app menu items (Ctrl+Cmd+F, Cmd+Q), About is the
/// native About panel, and there is no shortcuts sheet (the menu bar shows
/// the keys).
const _macHidden = {
  DesktopCommand.keepOnTop,
  DesktopCommand.fullScreen,
  DesktopCommand.shortcuts,
  DesktopCommand.about,
  DesktopCommand.quit,
};

/// The palette's actions on macOS ([mac] true) or elsewhere.
List<DesktopCommand> desktopPaletteCommandsFor({required bool mac}) => [
  for (final command in desktopPaletteCommands)
    if (!mac || !_macHidden.contains(command)) command,
];

/// The shortcut of [command] where it runs: on macOS ([mac]) the menu bar's
/// (Cmd where Linux has Ctrl; Space and the arrows are the same), null for
/// what the Mac does not have.
SingleActivator? commandActivator(DesktopCommand command, {required bool mac}) {
  final activator = command.activator;
  if (!mac || activator == null || _macHidden.contains(command)) {
    return mac ? null : activator;
  }
  if (!activator.control) return activator;
  return SingleActivator(activator.trigger, meta: true, shift: activator.shift);
}

/// The rows of the shortcuts sheet, by group.
const desktopSheetCommands = {
  DesktopCommandGroup.playback: [
    DesktopCommand.playPause,
    DesktopCommand.skipBack,
    DesktopCommand.skipForward,
    DesktopCommand.restart,
    DesktopCommand.next,
  ],
  DesktopCommandGroup.goTo: [
    DesktopCommand.home,
    DesktopCommand.library,
    DesktopCommand.upNext,
    DesktopCommand.search,
    DesktopCommand.you,
  ],
  DesktopCommandGroup.view: [
    DesktopCommand.palette,
    DesktopCommand.find,
    DesktopCommand.menu,
    DesktopCommand.fullScreen,
    DesktopCommand.playerOnly,
    DesktopCommand.settings,
    DesktopCommand.shortcuts,
    DesktopCommand.quit,
  ],
};

/// The key names of [activator] as chips: `Ctrl`, `Shift`, then the key; on
/// the Mac (a Cmd shortcut) `⇧`, `⌘`, then the key.
List<String> shortcutChips(AppLocalizations l10n, SingleActivator activator) {
  final key = activator.trigger;
  return [
    if (activator.control) 'Ctrl',
    if (activator.shift) activator.meta ? '⇧' : l10n.keyShift,
    if (activator.meta) '⌘',
    if (key == LogicalKeyboardKey.space)
      l10n.keySpace
    else if (key == LogicalKeyboardKey.arrowLeft)
      '←'
    else if (key == LogicalKeyboardKey.arrowRight)
      '→'
    else
      key.keyLabel,
  ];
}

/// The name of [command] in the palette, the menu and the sheet.
String desktopCommandLabel(
  AppLocalizations l10n,
  DesktopCommand command,
  PlaybackSettings settings,
) => switch (command) {
  DesktopCommand.playPause => l10n.menuPlayPause,
  DesktopCommand.skipBack => l10n.playerBack(settings.skipBack),
  DesktopCommand.skipForward => l10n.playerForward(settings.skipForward),
  DesktopCommand.restart => l10n.playerRestartEpisode,
  DesktopCommand.next => l10n.playerNextEpisode,
  DesktopCommand.home => l10n.navHome,
  DesktopCommand.library => l10n.navLibrary,
  DesktopCommand.upNext => l10n.queueTitle,
  DesktopCommand.search => l10n.navSearch,
  DesktopCommand.you => l10n.navYou,
  DesktopCommand.find => l10n.menuFind,
  DesktopCommand.palette => l10n.menuActions,
  DesktopCommand.menu => l10n.menuMainMenu,
  DesktopCommand.playerOnly => l10n.menuPlayerOnly,
  DesktopCommand.keepOnTop => l10n.shellPlayerOnlyKeepOnTop,
  DesktopCommand.fullScreen => l10n.menuFullScreen,
  DesktopCommand.importOpml => l10n.menuImportOpml,
  DesktopCommand.exportOpml => l10n.menuExportOpml,
  DesktopCommand.settings => l10n.settingsTitle,
  DesktopCommand.shortcuts => l10n.menuShortcuts,
  DesktopCommand.about => l10n.menuAbout,
  DesktopCommand.quit => l10n.menuQuit,
};

/// [text] in lower case and without accents, to compare what was typed with
/// a name.
String foldForSearch(String text) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñç';
  const to = 'aaaaeeeeiiiioooouuuunc';
  final buffer = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    final at = from.indexOf(char);
    buffer.write(at < 0 ? char : to[at]);
  }
  return buffer.toString();
}

/// The [commands] whose [label] contains [query] (ignoring case and accents),
/// in the same order; all of them for an empty query.
List<DesktopCommand> filterCommands(
  Iterable<DesktopCommand> commands,
  String query,
  String Function(DesktopCommand) label,
) {
  final wanted = foldForSearch(query.trim());
  return [
    for (final command in commands)
      if (wanted.isEmpty || foldForSearch(label(command)).contains(wanted))
        command,
  ];
}

/// Bumped to ask the header's ☰ menu to open (F10).
final appMenuRequestProvider = NotifierProvider<RequestCounter, int>(
  RequestCounter.new,
);

/// Bumped to ask the shell to open the action palette: the macOS menu bar
/// sits above the navigator, so it cannot open the dialog itself.
final paletteRequestProvider = NotifierProvider<RequestCounter, int>(
  RequestCounter.new,
);

class RequestCounter extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

/// Whether the window can be kept above the others here (false on Wayland,
/// and where there is no desktop window).
final keepOnTopSupportedProvider = FutureProvider<bool>(
  (ref) async =>
      await ref.watch(desktopWindowProvider)?.keepOnTopSupported() ?? false,
);

/// Whether [command] can run now: playback needs an episode (and Next a
/// queued one), the window actions need the desktop window.
bool desktopCommandEnabled(WidgetRef ref, DesktopCommand command) {
  final loaded = ref.read(playbackStateProvider).value?.episode != null;
  return switch (command) {
    DesktopCommand.playPause ||
    DesktopCommand.skipBack ||
    DesktopCommand.skipForward ||
    DesktopCommand.restart ||
    DesktopCommand.playerOnly => loaded,
    DesktopCommand.next =>
      loaded && (ref.read(queueProvider).value?.isNotEmpty ?? false),
    DesktopCommand.keepOnTop =>
      ref.read(desktopWindowProvider) != null &&
          (ref.read(keepOnTopSupportedProvider).value ?? true),
    DesktopCommand.fullScreen => ref.read(desktopWindowProvider) != null,
    _ => true,
  };
}

/// Runs [command]. [context] must have the shell's navigator above it: the
/// palette, the sheet and About open over the shell.
Future<void> runDesktopCommand(
  BuildContext context,
  WidgetRef ref,
  DesktopCommand command,
) async {
  final player = ref.read(episodePlayerProvider);
  final dispatcher = ref.read(shortcutDispatcherProvider);
  final window = ref.read(desktopWindowProvider);
  final settings =
      ref.read(playbackSettingsProvider).value ?? const PlaybackSettings();
  void skip(Duration delta) {
    final state = player.state;
    unawaited(player.seek(skipBy(state.position, delta, state.duration)));
  }

  switch (command) {
    case DesktopCommand.playPause:
      unawaited(player.state.playing ? player.pause() : player.resume());
    case DesktopCommand.skipBack:
      skip(-settings.skipBackDuration);
    case DesktopCommand.skipForward:
      skip(settings.skipForwardDuration);
    case DesktopCommand.restart:
      unawaited(player.seek(Duration.zero));
    case DesktopCommand.next:
      unawaited(ref.read(queueAdvancerProvider).playNext());
    case DesktopCommand.home:
      dispatcher.dispatch(ShortcutAction.home);
    case DesktopCommand.library:
      dispatcher.dispatch(ShortcutAction.library);
    case DesktopCommand.upNext:
      dispatcher.dispatch(ShortcutAction.upNext);
    case DesktopCommand.search || DesktopCommand.find:
      dispatcher.dispatch(ShortcutAction.search);
    case DesktopCommand.you:
      dispatcher.dispatch(ShortcutAction.you);
    case DesktopCommand.settings:
      dispatcher.dispatch(ShortcutAction.settings);
    case DesktopCommand.importOpml:
      dispatcher.dispatch(ShortcutAction.importOpml);
    case DesktopCommand.exportOpml:
      dispatcher.dispatch(ShortcutAction.exportOpml);
    case DesktopCommand.palette:
      await showCommandPalette(context, ref);
    case DesktopCommand.menu:
      ref.read(appMenuRequestProvider.notifier).request();
    case DesktopCommand.playerOnly:
      final mode = ref.read(playerOnlyModeProvider.notifier);
      if (ref.read(playerOnlyModeProvider)) {
        mode.exit();
      } else {
        mode.enter();
      }
    case DesktopCommand.keepOnTop:
      ref.read(keepOnTopProvider.notifier).toggle();
    case DesktopCommand.fullScreen:
      unawaited(window?.toggleFullScreen());
    case DesktopCommand.shortcuts:
      await showShortcutsSheet(context);
    case DesktopCommand.about:
      showAboutDialog(
        context: context,
        applicationName: AppLocalizations.of(context).appTitle,
        applicationVersion: appVersion,
      );
    case DesktopCommand.quit:
      if (window != null) {
        unawaited(window.close());
      } else {
        unawaited(SystemNavigator.pop());
      }
  }
}

class DesktopCommandIntent extends Intent {
  const DesktopCommandIntent(this.command);

  final DesktopCommand command;
}

/// The Ctrl shortcuts of Linux (S4): where [PlatformServices.ctrlShortcuts]
/// is true the shortcuts of [DesktopCommand] run over [child]; elsewhere this
/// is [child]. It must sit under the shell's navigator, and covers what is
/// shown in the shell (a dialog above it has its own keys).
///
/// On every platform it opens the palette when [paletteRequestProvider] is
/// bumped (the macOS Cmd+K), unless something is already open over the shell.
///
/// **Typing.** Space, the arrows and Ctrl+arrows are also what a text field
/// does with those keys, so those commands do nothing while an [EditableText]
/// has the focus (the same guard as the macOS menu bar).
class DesktopShortcuts extends ConsumerWidget {
  const DesktopShortcuts({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(paletteRequestProvider, (_, _) {
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        unawaited(showCommandPalette(context, ref));
      }
    });
    if (!ref.watch(platformServicesProvider).ctrlShortcuts) return child;
    return Actions(
      actions: {DesktopCommandIntent: _CommandAction(context, ref)},
      child: Shortcuts(
        shortcuts: {
          for (final command in DesktopCommand.values)
            if (command.activator != null)
              command.activator!: DesktopCommandIntent(command),
        },
        // Keys need a focused widget to start from.
        child: Focus(autofocus: true, child: child),
      ),
    );
  }
}

class _CommandAction extends Action<DesktopCommandIntent> {
  _CommandAction(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  @override
  bool isEnabled(DesktopCommandIntent intent) {
    final command = intent.command;
    if (command.editing && DesktopMenuBar.typing()) return false;
    return desktopCommandEnabled(ref, command);
  }

  @override
  Object? invoke(DesktopCommandIntent intent) {
    unawaited(runDesktopCommand(context, ref, intent.command));
    return null;
  }
}
