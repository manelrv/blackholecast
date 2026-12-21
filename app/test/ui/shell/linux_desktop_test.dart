import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:blackholecast/ui/shell/command_palette.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_platform_menu_delegate.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';
import '../../support/ax_tree_audit.dart';

/// The Linux desktop of S4 of `odd/tasks/desktop-windows-linux.md`: the
/// shell's own header bar with the window buttons, the ☰ menu, the Ctrl+K
/// action palette and the Ctrl shortcuts.
final l10n = lookupAppLocalizations(const Locale('en'));
final alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('one', duration: const Duration(minutes: 30)),
    episodeOf('two', duration: const Duration(minutes: 30)),
  ],
);

final bar = find.byKey(const ValueKey('top-bar'));
final barField = find.byKey(const ValueKey('top-bar-search'));
final menuButton = find.byKey(const ValueKey('top-bar-menu'));
final minimize = find.byKey(const ValueKey('window-minimize'));
final maximize = find.byKey(const ValueKey('window-maximize'));
final close = find.byKey(const ValueKey('window-close'));
final paletteField = find.byKey(const ValueKey('palette-field'));

Finder menuItem(String name) => find.byKey(ValueKey('app-menu-$name'));
Finder paletteRow(String name) => find.byKey(ValueKey('palette-$name'));

Future<({FakeDesktopWindow window, FakeEpisodePlayer player})> open(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.linux,
  FakeDesktopWindow? window,
  double width = 1300,
  bool loaded = false,
  bool playing = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  if (platform == TargetPlatform.macOS) {
    // The native menu bar needs a delegate in the test.
    final binding = WidgetsBinding.instance;
    final old = binding.platformMenuDelegate;
    binding.platformMenuDelegate = FakePlatformMenuDelegate();
    addTearDown(() => binding.platformMenuDelegate = old);
  }
  final win = window ?? FakeDesktopWindow();
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    player: player,
    tab: ShellTab.home,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
      desktopWindowProvider.overrideWithValue(win),
    ],
  );
  if (loaded) {
    player.emit(
      PlaybackState(
        podcast: alpha,
        episode: alpha.episodes.first,
        playing: playing,
        position: const Duration(minutes: 5),
        duration: const Duration(minutes: 30),
      ),
    );
    await tester.pumpAndSettle();
  }
  return (window: win, player: player);
}

/// Ctrl (and Shift) held while [key] is pressed.
Future<void> chord(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('root modals hide and restore sidebar semantics', (tester) async {
    final watcher = AxTreeWatcher.start(tester);
    await open(tester);
    await tester.pumpAndSettle();
    final collapse = find.semantics.byPredicate(
      (node) => node.getSemanticsData().tooltip == l10n.shellSidebarCollapse,
    );
    expect(collapse, findsOneWidget);
    await chord(tester, LogicalKeyboardKey.keyK);
    expect(paletteField, findsOneWidget);
    expect(collapse, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(paletteField, findsNothing);
    expect(collapse, findsOneWidget);

    final context = tester.element(barField);
    final sheet = showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (_) => const Text('Root sheet probe'),
    );
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('Root sheet probe'), findsOneWidget);
    expect(collapse, findsNothing);
    Navigator.of(context, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    await sheet;
    expect(collapse, findsOneWidget);
    watcher.expectValid();
  });

  group('header bar', () {
    testWidgets('is the only top of the window: 56 dp, the field centred '
        '(at most 440 dp), the ☰ menu and the three buttons at the end, '
        'no account button', (tester) async {
      await open(tester);
      expect(bar, findsOneWidget);
      expect(tester.getSize(bar).height, 56);
      expect(tester.getSize(bar).width, 1300);
      expect(tester.getSize(barField).width, lessThanOrEqualTo(440));
      expect(
        tester.getCenter(barField).dx,
        closeTo(tester.getCenter(bar).dx, 60),
      );
      expect(find.byKey(const ValueKey('top-bar-account')), findsNothing);
      // The end: ☰, minimize, maximize, close, in that order, 44 dp each.
      final xs = [
        for (final f in [menuButton, minimize, maximize, close])
          tester.getCenter(f).dx,
      ];
      expect(xs, orderedEquals([...xs]..sort()));
      expect(tester.getSize(close).width, greaterThanOrEqualTo(44));
      expect(tester.getTopRight(close).dx, lessThanOrEqualTo(1300));
      // The field says Ctrl F.
      for (final key in ['Ctrl', 'F']) {
        expect(
          find.descendant(of: barField, matching: find.text(key)),
          findsOneWidget,
        );
      }
    });

    testWidgets('the buttons minimize, maximize and close the window', (
      tester,
    ) async {
      final (:window, player: _) = await open(tester);
      await tester.tap(minimize);
      await tester.tap(maximize);
      await tester.tap(close);
      await tester.pump();
      expect(window.calls, ['minimize', 'toggleMaximize', 'close']);
    });

    testWidgets('the maximize button turns into restore while maximized', (
      tester,
    ) async {
      final (:window, player: _) = await open(tester);
      expect(find.byTooltip(l10n.windowMaximize), findsOneWidget);
      window.maximizedNotifier.value = true;
      await tester.pump();
      expect(find.byTooltip(l10n.windowRestore), findsOneWidget);
      expect(find.byTooltip(l10n.windowMaximize), findsNothing);
    });

    testWidgets('dragging the header moves the window and a double tap '
        'maximizes it', (tester) async {
      final (:window, player: _) = await open(tester);
      final start = tester.getTopLeft(bar) + const Offset(700, 6);
      await tester.dragFrom(start, const Offset(40, 20));
      await tester.pumpAndSettle();
      expect(window.calls, contains('startDrag'));
      window.calls.clear();
      await tester.tapAt(start);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      expect(window.calls, ['zoom']);
    });

    testWidgets('the macOS bar keeps its traffic-light room, 52 dp and the '
        'account button, and has no ☰ or window buttons', (tester) async {
      await open(tester, platform: TargetPlatform.macOS);
      expect(tester.getSize(bar).height, 52);
      expect(find.byKey(const ValueKey('top-bar-account')), findsOneWidget);
      expect(menuButton, findsNothing);
      expect(close, findsNothing);
    });
  });

  group('☰ menu', () {
    testWidgets('opens from the button and from F10; rows are 40 dp', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      expect(menuItem('settings'), findsOneWidget);
      expect(tester.getSize(menuItem('settings')).height, 40);
      expect(find.text(l10n.menuQuit), findsOneWidget);
      await tester.tapAt(const Offset(10, 800));
      await tester.pumpAndSettle();
      expect(menuItem('settings'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      expect(menuItem('settings'), findsOneWidget);
    });

    testWidgets('lists the actions with their shortcuts; Quit closes the '
        'window', (tester) async {
      final (:window, player: _) = await open(tester);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      for (final name in [
        'palette',
        'find',
        'playPause',
        'next',
        'restart',
        'playerOnly',
        'keepOnTop',
        'fullScreen',
        'importOpml',
        'exportOpml',
        'settings',
        'shortcuts',
        'about',
        'quit',
      ]) {
        expect(menuItem(name), findsOneWidget, reason: name);
      }
      await tester.tap(menuItem('quit'));
      await tester.pumpAndSettle();
      expect(window.calls, ['close']);
    });

    testWidgets('Keep on top is disabled with its reason where the '
        'compositor does not allow it (Wayland)', (tester) async {
      await open(tester, window: FakeDesktopWindow(keepOnTop: false));
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      expect(find.text(l10n.keepOnTopUnavailableShort), findsOneWidget);
      expect(
        tester.widget<MenuItemButton>(menuItem('keepOnTop')).onPressed,
        isNull,
      );
    });

    testWidgets('Actions… opens the palette', (tester) async {
      await open(tester);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      await tester.tap(menuItem('palette'));
      await tester.pumpAndSettle();
      expect(paletteField, findsOneWidget);
    });

    testWidgets('Settings opens Settings', (tester) async {
      await open(tester);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      await tester.tap(menuItem('settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });

  group('action palette', () {
    testWidgets('Ctrl+K opens it with grouped actions and shortcut chips; '
        'Esc closes it', (tester) async {
      await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyK);
      expect(paletteField, findsOneWidget);
      expect(find.text(l10n.menuPlayback), findsOneWidget);
      expect(find.text(l10n.paletteGroupGo), findsOneWidget);
      expect(find.text(l10n.paletteGroupView), findsOneWidget);
      expect(
        find.descendant(
          of: paletteRow('playerOnly'),
          matching: find.text('Shift'),
        ),
        findsOneWidget,
      );
      expect(tester.getSize(paletteRow('home')).height, 40);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(paletteField, findsNothing);
    });

    testWidgets('typing filters by name, ignoring case and accents; nothing '
        'matching says so', (tester) async {
      await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyK);
      await tester.enterText(paletteField, 'FORWARD');
      await tester.pump();
      expect(paletteRow('skipForward'), findsOneWidget);
      expect(paletteRow('home'), findsNothing);
      await tester.enterText(paletteField, 'zzzz');
      await tester.pump();
      expect(find.text(l10n.paletteEmpty), findsOneWidget);
    });

    testWidgets('the arrows move the highlight and Enter runs it', (
      tester,
    ) async {
      final (window: _, :player) = await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyK);
      // The first row (Play/Pause) is highlighted: ↓ goes to Back, ↓ to
      // Forward, ↑ to Back again.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(paletteField, findsNothing);
      expect(player.seekCalls, [
        const Duration(minutes: 5) - const Duration(seconds: 15),
      ]);
    });

    testWidgets('Enter on the first row runs it and a click runs a row', (
      tester,
    ) async {
      final (window: _, :player) = await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyK);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(player.pauseCalls + player.resumeCalls, 1);

      await chord(tester, LogicalKeyboardKey.keyK);
      await tester.enterText(paletteField, 'keyboard');
      await tester.pump();
      await tester.tap(paletteRow('shortcuts'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.shortcutsTypingNote), findsOneWidget);
    });

    testWidgets('actions that need an episode are not listed without one', (
      tester,
    ) async {
      await open(tester);
      await chord(tester, LogicalKeyboardKey.keyK);
      expect(paletteRow('playPause'), findsNothing);
      expect(paletteRow('home'), findsOneWidget);
    });
  });

  group('shortcuts', () {
    testWidgets('Ctrl+1..5 go to the destinations, Ctrl+, opens Settings', (
      tester,
    ) async {
      await open(tester);
      await chord(tester, LogicalKeyboardKey.digit3);
      expect(find.text(l10n.queueEmpty), findsOneWidget);
      await chord(tester, LogicalKeyboardKey.digit2);
      expect(find.text('Alpha'), findsWidgets);
      await chord(tester, LogicalKeyboardKey.comma);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('Ctrl+F focuses the header field and shows Discover', (
      tester,
    ) async {
      await open(tester);
      await chord(tester, LogicalKeyboardKey.keyF);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: barField,
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
    });

    testWidgets('Space, the arrows and Ctrl+arrows control playback', (
      tester,
    ) async {
      final (window: _, :player) = await open(
        tester,
        loaded: true,
        playing: true,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(player.pauseCalls, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(player.seekCalls.last, const Duration(minutes: 5, seconds: 30));
      await chord(tester, LogicalKeyboardKey.arrowLeft);
      expect(player.seekCalls.last, Duration.zero);
    });

    testWidgets('Space and the arrows keep typing in a text field', (
      tester,
    ) async {
      final (window: _, :player) = await open(
        tester,
        loaded: true,
        playing: true,
      );
      await tester.tap(barField);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await chord(tester, LogicalKeyboardKey.arrowRight);
      expect(player.pauseCalls, 0);
      expect(player.seekCalls, isEmpty);
    });

    testWidgets('Ctrl+Shift+M toggles the player-only mode and shrinks the '
        'window', (tester) async {
      final (:window, player: _) = await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      expect(window.calls, ['playerOnly:true']);
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      expect(window.calls.contains('playerOnly:false'), isTrue);
    });

    testWidgets('Ctrl+Shift+M does nothing without an episode', (tester) async {
      final (:window, player: _) = await open(tester);
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      expect(window.calls, isEmpty);
    });

    testWidgets('Ctrl+Q closes the window and F11 toggles full screen', (
      tester,
    ) async {
      final (:window, player: _) = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await chord(tester, LogicalKeyboardKey.keyQ);
      expect(window.calls, ['toggleFullScreen', 'close']);
    });

    testWidgets('Ctrl+F1 shows the shortcuts sheet', (tester) async {
      await open(tester);
      await chord(tester, LogicalKeyboardKey.f1);
      expect(find.byKey(const ValueKey('shortcuts-sheet')), findsOneWidget);
      expect(find.text(l10n.menuShortcuts), findsWidgets);
      expect(find.text(l10n.shortcutsTypingNote), findsOneWidget);
    });

    testWidgets('macOS has none of these: Ctrl+K opens nothing', (
      tester,
    ) async {
      final (:window, player: _) = await open(
        tester,
        platform: TargetPlatform.macOS,
      );
      await chord(tester, LogicalKeyboardKey.keyK);
      expect(paletteField, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await chord(tester, LogicalKeyboardKey.keyQ);
      expect(window.calls, isEmpty);
    });
  });

  group('player-only (mini window)', () {
    final pin = find.byKey(const ValueKey('player-only-keep-on-top'));
    final miniPalette = find.byKey(const ValueKey('player-only-palette'));
    final miniClose = find.byKey(const ValueKey('player-only-close'));

    testWidgets('Keep on top is a switch where the compositor allows it', (
      tester,
    ) async {
      final (:window, player: _) = await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(window.calls.last, 'onTop:true');
    });

    testWidgets('on Wayland the pin opens the compositor window menu', (
      tester,
    ) async {
      final (:window, player: _) = await open(
        tester,
        window: FakeDesktopWindow(keepOnTop: false),
        loaded: true,
      );
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      expect(tester.widget<IconButton>(pin).onPressed, isNotNull);
      expect(find.byTooltip(l10n.keepOnTopWindowMenu), findsOneWidget);
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(window.calls, ['playerOnly:true', 'windowMenu']);
      expect(find.text(l10n.keepOnTopWindowMenuFailed), findsNothing);
    });

    testWidgets(
      'if the window menu cannot open, a snackbar explains Alt+Space',
      (tester) async {
        final (:window, player: _) = await open(
          tester,
          window: FakeDesktopWindow(keepOnTop: false, windowMenu: false),
          loaded: true,
        );
        await chord(tester, LogicalKeyboardKey.keyM, shift: true);
        await tester.tap(pin);
        await tester.pumpAndSettle();
        expect(window.calls, ['playerOnly:true', 'windowMenu']);
        expect(find.text(l10n.keepOnTopWindowMenuFailed), findsOneWidget);
        expect(l10n.keepOnTopWindowMenuFailed, contains('Alt+Space'));
      },
    );

    for (final wayland in [false, true]) {
      testWidgets('tooltips fit inside the 360 dp mini window '
          '(${wayland ? 'Wayland' : 'X11'} pin)', (tester) async {
        await open(
          tester,
          window: FakeDesktopWindow(keepOnTop: !wayland),
          loaded: true,
        );
        await chord(tester, LogicalKeyboardKey.keyM, shift: true);
        tester.view.physicalSize = const Size(360, 600);
        await tester.pumpAndSettle();
        final text = wayland
            ? l10n.keepOnTopWindowMenu
            : l10n.shellPlayerOnlyKeepOnTop;
        await tester.longPress(pin);
        await tester.pumpAndSettle();
        final box = tester.getRect(find.text(text).last);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(360));
        final tip = tester.getRect(
          find
              .ancestor(
                of: find.text(text).last,
                matching: find.byType(Container),
              )
              .first,
        );
        expect(tip.left, greaterThanOrEqualTo(0));
        expect(tip.right, lessThanOrEqualTo(360));
        // Wrapped well inside the window, not edge to edge.
        expect(tip.width, lessThanOrEqualTo(280));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the palette button is neutral on Linux, ⌘ on macOS', (
      tester,
    ) async {
      await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      expect(
        find.descendant(
          of: miniPalette,
          matching: find.byIcon(Icons.keyboard_command_key),
        ),
        findsNothing,
      );
      await tester.tap(miniPalette);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byIcon(Icons.keyboard_command_key),
        ),
        findsNothing,
      );
    });

    testWidgets('the minimal header has the palette and Close on Linux', (
      tester,
    ) async {
      final (:window, player: _) = await open(tester, loaded: true);
      await chord(tester, LogicalKeyboardKey.keyM, shift: true);
      await tester.tap(miniPalette);
      await tester.pumpAndSettle();
      expect(paletteField, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(miniClose);
      expect(window.calls.last, 'close');
    });

    testWidgets('macOS has neither', (tester) async {
      await open(tester, platform: TargetPlatform.macOS, loaded: true);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      );
      container.read(playerOnlyModeProvider.notifier).enter();
      await tester.pumpAndSettle();
      expect(pin, findsOneWidget);
      expect(miniPalette, findsNothing);
      expect(miniClose, findsNothing);
    });
  });

  for (final (platform, icon) in [
    (TargetPlatform.macOS, Icons.keyboard_command_key),
    (TargetPlatform.linux, Icons.bolt_outlined),
  ]) {
    testWidgets('the palette field icon on $platform', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformServicesProvider.overrideWithValue(
              platformServicesFor(platform),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: CommandPalette(commands: const [], label: (c) => c.name),
            ),
          ),
        ),
      );
      expect(find.byIcon(icon), findsOneWidget);
      expect(
        find.byIcon(Icons.keyboard_command_key),
        platform == TargetPlatform.macOS ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('the Spanish header and palette use the tú strings', (
    tester,
  ) async {
    final es = lookupAppLocalizations(const Locale('es'));
    expect(es.paletteHint, 'Escribe una acción');
    expect(es.keepOnTopWindowMenu, contains('Siempre encima'));
    expect(es.keepOnTopWindowMenuFailed, contains('Alt+Espacio'));
    expect(es.menuMainMenu, 'Menú principal');
  });
}
