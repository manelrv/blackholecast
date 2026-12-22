import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/episode_player.dart';
import '../domain/playback_settings.dart';
import '../domain/shortcuts.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/providers.dart';
import '../state/update_required.dart';
import 'desktop_commands.dart';

/// The native menu bar (macOS, T3c): app, File, Playback, Go and Window
/// menus with their keyboard shortcuts, drawn by the system.
///
/// Navigation goes through [ShortcutDispatcher] (the shell runs it) and
/// playback through the same player and queue the on-screen controls use.
/// Only where [PlatformServices.menuBar] is true; elsewhere this is [child].
///
/// **Typing.** Space, the arrows and Cmd+arrows are also what a text field
/// does with those keys. Flutter's macOS embedding offers every key
/// equivalent to the framework first, so a focused text field takes them and
/// the menu never sees them; as a second guard the items that share keys
/// with editing do nothing while an [EditableText] has the focus ([typing]).
class DesktopMenuBar extends ConsumerWidget {
  const DesktopMenuBar({super.key, required this.child});

  final Widget child;

  /// True while a text field has the keyboard focus.
  static bool typing() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(platformServicesProvider).menuBar) return child;
    final l10n = AppLocalizations.of(context);
    final loaded = ref.watch(
      playbackStateProvider.select((s) => s.value?.episode != null),
    );
    final hasNext = ref.watch(queueProvider).value?.isNotEmpty ?? false;
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    // The update screen blocks everything (D57): no item acts behind it.
    final blocked = ref.watch(updateRequiredProvider);
    final player = ref.read(episodePlayerProvider);
    final dispatcher = ref.read(shortcutDispatcherProvider);

    // An item that plays: disabled with nothing loaded. [keys] items are
    // those that share their keys with text editing.
    VoidCallback? whenLoaded(VoidCallback run, {bool keys = false}) {
      if (!loaded) return null;
      return () {
        if (keys && typing()) return;
        run();
      };
    }

    void go(ShortcutAction action) => dispatcher.dispatch(action);
    void skip(Duration delta) {
      final state = player.state;
      unawaited(player.seek(skipBy(state.position, delta, state.duration)));
    }

    PlatformMenuItem item(
      String label,
      VoidCallback? onSelected,
      MenuSerializableShortcut? shortcut,
    ) => PlatformMenuItem(
      label: label,
      shortcut: shortcut,
      onSelected: blocked ? null : onSelected,
    );

    SingleActivator cmd(LogicalKeyboardKey k, {bool shift = false}) =>
        SingleActivator(k, meta: true, shift: shift);
    PlatformMenuItem goTo(
      String label,
      ShortcutAction action,
      MenuSerializableShortcut shortcut,
    ) => item(label, () => go(action), shortcut);

    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: l10n.appTitle,
          menus: [
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.about,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                item(
                  l10n.menuSettings,
                  () => go(ShortcutAction.settings),
                  cmd(LogicalKeyboardKey.comma),
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.servicesSubmenu,
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hide,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hideOtherApplications,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.showAllApplications,
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.quit,
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l10n.menuFile,
          menus: [
            item(
              l10n.menuImportOpml,
              () => go(ShortcutAction.importOpml),
              null,
            ),
            item(
              l10n.menuExportOpml,
              () => go(ShortcutAction.exportOpml),
              null,
            ),
          ],
        ),
        PlatformMenu(
          label: l10n.menuPlayback,
          menus: [
            PlatformMenuItemGroup(
              members: [
                item(
                  l10n.menuPlayPause,
                  whenLoaded(() {
                    final state = player.state;
                    unawaited(state.playing ? player.pause() : player.resume());
                  }, keys: true),
                  const SingleActivator(LogicalKeyboardKey.space),
                ),
                item(
                  l10n.playerBack(settings.skipBack),
                  whenLoaded(
                    () => skip(-settings.skipBackDuration),
                    keys: true,
                  ),
                  const SingleActivator(LogicalKeyboardKey.arrowLeft),
                ),
                item(
                  l10n.playerForward(settings.skipForward),
                  whenLoaded(
                    () => skip(settings.skipForwardDuration),
                    keys: true,
                  ),
                  const SingleActivator(LogicalKeyboardKey.arrowRight),
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                item(
                  l10n.playerRestartEpisode,
                  whenLoaded(
                    () => unawaited(ref.read(queueAdvancerProvider).previous()),
                    keys: true,
                  ),
                  cmd(LogicalKeyboardKey.arrowLeft),
                ),
                item(
                  l10n.playerNextEpisode,
                  loaded && hasNext
                      ? () {
                          if (typing()) return;
                          unawaited(ref.read(queueAdvancerProvider).playNext());
                        }
                      : null,
                  cmd(LogicalKeyboardKey.arrowRight),
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                item(
                  l10n.menuPlayerOnly,
                  whenLoaded(() {
                    final mode = ref.read(playerOnlyModeProvider.notifier);
                    if (ref.read(playerOnlyModeProvider)) {
                      mode.exit();
                    } else {
                      mode.enter();
                    }
                  }),
                  cmd(LogicalKeyboardKey.keyM, shift: true),
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l10n.menuGo,
          menus: [
            PlatformMenuItemGroup(
              members: [
                goTo(
                  l10n.navHome,
                  ShortcutAction.home,
                  cmd(LogicalKeyboardKey.digit1),
                ),
                goTo(
                  l10n.navLibrary,
                  ShortcutAction.library,
                  cmd(LogicalKeyboardKey.digit2),
                ),
                goTo(
                  l10n.queueTitle,
                  ShortcutAction.upNext,
                  cmd(LogicalKeyboardKey.digit3),
                ),
                goTo(
                  l10n.navSearch,
                  ShortcutAction.search,
                  cmd(LogicalKeyboardKey.digit4),
                ),
                goTo(
                  l10n.navYou,
                  ShortcutAction.you,
                  cmd(LogicalKeyboardKey.digit5),
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                goTo(
                  l10n.menuFind,
                  ShortcutAction.search,
                  cmd(LogicalKeyboardKey.keyF),
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l10n.menuView,
          menus: [
            PlatformMenuItemGroup(
              members: [
                item(
                  l10n.menuActionPalette,
                  () => ref.read(paletteRequestProvider.notifier).request(),
                  cmd(LogicalKeyboardKey.keyK),
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: l10n.menuWindow,
          menus: const [
            PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.minimizeWindow,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.zoomWindow,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.toggleFullScreen,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.arrangeWindowsInFront,
                ),
              ],
            ),
          ],
        ),
      ],
      child: child,
    );
  }
}
