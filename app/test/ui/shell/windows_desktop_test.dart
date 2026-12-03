import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// The Windows desktop of S10 of `odd/tasks/desktop-windows-linux.md`: the
/// Linux header bar with Windows-style caption buttons on the right.
final l10n = lookupAppLocalizations(const Locale('en'));
final alpha = podcastOf('Alpha', episodes: [episodeOf('one')]);

final bar = find.byKey(const ValueKey('top-bar'));
final menuButton = find.byKey(const ValueKey('top-bar-menu'));
final minimize = find.byKey(const ValueKey('window-minimize'));
final maximize = find.byKey(const ValueKey('window-maximize'));
final close = find.byKey(const ValueKey('window-close'));

Future<FakeDesktopWindow> open(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.windows,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1300, 900);
  addTearDown(tester.view.reset);
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final window = FakeDesktopWindow();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: ShellTab.home,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
      desktopWindowProvider.overrideWithValue(window),
    ],
  );
  return window;
}

void main() {
  group('Windows caption buttons', () {
    testWidgets('are square 46 x 32 dp areas flush with the top right corner, '
        'after the ☰ menu, in the order minimize, maximize, close', (
      tester,
    ) async {
      await open(tester);
      for (final b in [minimize, maximize, close]) {
        expect(tester.getSize(b), const Size(46, 32));
      }
      expect(tester.getTopRight(close), tester.getTopRight(bar));
      expect(tester.getTopRight(maximize).dx, tester.getTopLeft(close).dx);
      expect(tester.getTopRight(minimize).dx, tester.getTopLeft(maximize).dx);
      expect(
        tester.getCenter(menuButton).dx,
        lessThan(tester.getCenter(minimize).dx),
      );
    });

    testWidgets('minimize, maximize and close call the window', (tester) async {
      final window = await open(tester);
      await tester.tap(minimize);
      await tester.tap(maximize);
      await tester.tap(close);
      await tester.pump();
      expect(window.calls, ['minimize', 'toggleMaximize', 'close']);
    });

    testWidgets('maximize turns into restore while maximized, and each button '
        'has its tooltip', (tester) async {
      final window = await open(tester);
      expect(find.byTooltip(l10n.windowMinimize), findsOneWidget);
      expect(find.byTooltip(l10n.windowMaximize), findsOneWidget);
      expect(find.byTooltip(l10n.windowClose), findsOneWidget);
      window.maximizedNotifier.value = true;
      await tester.pump();
      expect(find.byTooltip(l10n.windowRestore), findsOneWidget);
      expect(find.byTooltip(l10n.windowMaximize), findsNothing);
    });

    testWidgets('hovering lights the area; close turns red', (tester) async {
      await open(tester);
      Color? fill(Finder button) => tester
          .widget<ColoredBox>(
            find.descendant(of: button, matching: find.byType(ColoredBox)),
          )
          .color;
      expect(fill(close), Colors.transparent);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(close));
      await tester.pump();
      expect(fill(close), const Color(0xFFC42B1C));
      await mouse.moveTo(tester.getCenter(minimize));
      await tester.pump();
      expect(fill(close), Colors.transparent);
      expect(fill(minimize), isNot(Colors.transparent));
      expect(fill(minimize), isNot(const Color(0xFFC42B1C)));
    });

    testWidgets('dragging the header moves the window and a double tap '
        'maximizes it', (tester) async {
      final window = await open(tester);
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

    testWidgets('Linux keeps its 44 dp icon buttons', (tester) async {
      await open(tester, platform: TargetPlatform.linux);
      expect(tester.getSize(close).width, greaterThanOrEqualTo(44));
      expect(tester.widget(close), isA<IconButton>());
    });
  });

  group('Windows shortcuts', () {
    testWidgets(
      'Ctrl+K opens the action palette and Ctrl+Q closes the window',
      (tester) async {
        final window = await open(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('palette-field')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(window.calls, contains('close'));
      },
    );
  });
}
