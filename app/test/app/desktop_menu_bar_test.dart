import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:blackholecast/ui/shell/player_only_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_opml_files.dart';
import '../support/fake_platform_menu_delegate.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

final alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('one', duration: const Duration(minutes: 30)),
    episodeOf('two', duration: const Duration(minutes: 30)),
  ],
);

const cmd = SingleActivator(LogicalKeyboardKey.keyF, meta: true);

SingleActivator meta(LogicalKeyboardKey key, {bool shift = false}) =>
    SingleActivator(key, meta: true, shift: shift);

/// The app with the macOS menu bar (or [platform]'s services) over a fake
/// native menu.
Future<({FakePlatformMenuDelegate menu, FakeEpisodePlayer player})> open(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.macOS,
  String locale = 'en',
  FakeQueueRepository? queue,
  FakeOpmlFilePicker? picker,
  bool loaded = true,
  bool subscribed = true,
  bool playing = false,
}) async {
  final binding = WidgetsBinding.instance;
  final old = binding.platformMenuDelegate;
  final menu = FakePlatformMenuDelegate();
  binding.platformMenuDelegate = menu;
  addTearDown(() => binding.platformMenuDelegate = old);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository(subscribed ? [alpha] : []),
    player: player,
    queue: queue,
    locale: locale,
    tab: ShellTab.home,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
      if (picker != null) opmlFilePickerProvider.overrideWithValue(picker),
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
  return (menu: menu, player: player);
}

void select(PlatformMenuItem item) {
  expect(item.onSelected, isNotNull, reason: item.label);
  item.onSelected!();
}

int selectedTab(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

void main() {
  group('menu bar', () {
    testWidgets('macOS: the five menus, in order', (tester) async {
      final (:menu, :player) = await open(tester);
      expect(menu.titles, [
        'BlackholeCast',
        'File',
        'Playback',
        'Go',
        'View',
        'Window',
      ]);
    });

    testWidgets('items carry their keyboard shortcuts', (tester) async {
      final (:menu, :player) = await open(tester);
      void expectKey(String label, SingleActivator key) {
        final shortcut = menu.item(label).shortcut as SingleActivator?;
        expect(shortcut, isNotNull, reason: label);
        expect(shortcut!.trigger, key.trigger, reason: label);
        expect(shortcut.meta, key.meta, reason: label);
        expect(shortcut.shift, key.shift, reason: label);
        expect(shortcut.control, isFalse, reason: label);
        expect(shortcut.alt, isFalse, reason: label);
      }

      expectKey('Settings…', meta(LogicalKeyboardKey.comma));
      expectKey('Play/Pause', const SingleActivator(LogicalKeyboardKey.space));
      expectKey(
        'Back 15 seconds',
        const SingleActivator(LogicalKeyboardKey.arrowLeft),
      );
      expectKey(
        'Forward 30 seconds',
        const SingleActivator(LogicalKeyboardKey.arrowRight),
      );
      expectKey('Previous episode', meta(LogicalKeyboardKey.arrowLeft));
      expectKey('Next episode', meta(LogicalKeyboardKey.arrowRight));
      expectKey('Player only mode', meta(LogicalKeyboardKey.keyM, shift: true));
      expectKey('Home', meta(LogicalKeyboardKey.digit1));
      expectKey('Library', meta(LogicalKeyboardKey.digit2));
      expectKey('Up Next', meta(LogicalKeyboardKey.digit3));
      expectKey('Search', meta(LogicalKeyboardKey.digit4));
      expectKey('Find', meta(LogicalKeyboardKey.keyF));
      expectKey('You', meta(LogicalKeyboardKey.digit5));
      expectKey('Action palette…', meta(LogicalKeyboardKey.keyK));
      expect(menu.item('Import OPML…'), isNotNull);
      expect(menu.item('Export OPML…'), isNotNull);
    });

    for (final (locale, titles, play) in [
      (
        'es',
        ['BlackholeCast', 'Archivo', 'Reproducción', 'Ir', 'Ver', 'Ventana'],
        'Reproducir/Pausar',
      ),
      (
        'ca',
        [
          'BlackholeCast',
          'Fitxer',
          'Reproducció',
          'Anar',
          'Visualització',
          'Finestra',
        ],
        'Reprodueix/Pausa',
      ),
    ]) {
      testWidgets('labels in $locale', (tester) async {
        final (:menu, :player) = await open(tester, locale: locale);
        expect(menu.titles, titles);
        expect(menu.item(play).shortcut, isNotNull);
      });
    }

    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.windows,
    ]) {
      testWidgets('no menu bar on $platform', (tester) async {
        final (:menu, :player) = await open(tester, platform: platform);
        expect(menu.setCalls, 0);
        expect(menu.menus, isEmpty);
      });
    }
  });

  group('action palette', () {
    final paletteField = find.byKey(const ValueKey('palette-field'));

    for (final (locale, view, label) in [
      ('en', 'View', 'Action palette…'),
      ('es', 'Ver', 'Paleta de acciones…'),
      ('ca', 'Visualització', "Paleta d'accions…"),
    ]) {
      testWidgets('the View menu has the item, with Cmd+K, in $locale', (
        tester,
      ) async {
        final (:menu, :player) = await open(tester, locale: locale);
        final viewMenu = menu.menus.firstWhere((m) => m.label == view);
        expect(
          (viewMenu as PlatformMenu).menus
              .expand((m) => m is PlatformMenuItemGroup ? m.members : [m])
              .map((m) => m.label),
          [label],
        );
        final shortcut = menu.item(label).shortcut as SingleActivator;
        expect(shortcut.trigger, LogicalKeyboardKey.keyK);
        expect(shortcut.meta, isTrue);
        expect(shortcut.control, isFalse);
        expect(shortcut.shift, isFalse);
      });
    }

    testWidgets('Cmd+K opens the palette; Cmd+K again does not stack a '
        'second one', (tester) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Action palette…'));
      await tester.pumpAndSettle();
      expect(paletteField, findsOneWidget);
      select(menu.item('Action palette…'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(paletteField, findsNothing);
    });

    testWidgets('the chips are the Mac shortcuts', (tester) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Action palette…'));
      await tester.pumpAndSettle();
      Finder chip(String row, String text) => find.descendant(
        of: find.byKey(ValueKey('palette-$row')),
        matching: find.text(text),
      );
      expect(chip('home', '⌘'), findsOneWidget);
      expect(chip('home', '1'), findsOneWidget);
      expect(chip('find', '⌘'), findsOneWidget);
      expect(chip('playerOnly', '⇧'), findsOneWidget);
      expect(chip('playerOnly', '⌘'), findsOneWidget);
      expect(chip('settings', '⌘'), findsOneWidget);
      expect(chip('restart', '⌘'), findsOneWidget);
      expect(chip('restart', '←'), findsOneWidget);
      expect(chip('playPause', 'Space'), findsOneWidget);
      expect(find.text('Ctrl'), findsNothing);
      expect(find.text('Shift'), findsNothing);
    });

    testWidgets('the Linux-only actions are not listed; the rest run', (
      tester,
    ) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Action palette…'));
      await tester.pumpAndSettle();
      for (final name in [
        'keepOnTop',
        'fullScreen',
        'shortcuts',
        'about',
        'quit',
      ]) {
        expect(
          find.byKey(ValueKey('palette-$name')),
          findsNothing,
          reason: name,
        );
      }
      expect(find.byKey(const ValueKey('palette-importOpml')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('palette-library')));
      await tester.pumpAndSettle();
      expect(paletteField, findsNothing);
      expect(selectedTab(tester), 1);
    });

    testWidgets('Linux still has Ctrl chips and every action', (tester) async {
      await open(tester, platform: TargetPlatform.linux);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(paletteField, findsOneWidget);
      expect(find.text('Ctrl'), findsWidgets);
      expect(find.text('⌘'), findsNothing);
      expect(find.byKey(const ValueKey('palette-quit')), findsOneWidget);
    });
  });

  group('playback items', () {
    testWidgets('Play/Pause resumes, then pauses', (tester) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Play/Pause'));
      await tester.pumpAndSettle();
      expect(player.resumeCalls, 1);
      player.emit(player.state.copyWith(playing: true));
      await tester.pumpAndSettle();
      select(menu.item('Play/Pause'));
      expect(player.pauseCalls, 1);
    });

    testWidgets('skips seek by the settings and Previous restarts after 30 s', (
      tester,
    ) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Back 15 seconds'));
      select(menu.item('Forward 30 seconds'));
      select(menu.item('Previous episode'));
      expect(player.seekCalls, [
        const Duration(minutes: 4, seconds: 45),
        const Duration(minutes: 5, seconds: 15),
        Duration.zero,
      ]);
    });

    testWidgets('Previous right after a Next goes back to the episode', (
      tester,
    ) async {
      final queue = FakeQueueRepository([(alpha, alpha.episodes.last)]);
      final (:menu, :player) = await open(tester, queue: queue);
      select(menu.item('Next episode'));
      await tester.pumpAndSettle();
      select(menu.item('Previous episode'));
      await tester.pumpAndSettle();
      expect(player.playCalls.map((e) => e.$2.guid), [
        'two',
        alpha.episodes.first.guid,
      ]);
      expect(player.seekCalls, isEmpty);
      expect(queue.current.map((e) => e.episode.guid), ['two']);
    });

    testWidgets('Next episode plays the first queued episode', (tester) async {
      final queue = FakeQueueRepository([(alpha, alpha.episodes.last)]);
      final (:menu, :player) = await open(tester, queue: queue);
      select(menu.item('Next episode'));
      await tester.pumpAndSettle();
      expect(player.playCalls.map((e) => e.$2.guid), ['two']);
    });

    testWidgets('disabled with nothing loaded or nothing queued', (
      tester,
    ) async {
      final (:menu, :player) = await open(tester, loaded: false);
      for (final label in [
        'Play/Pause',
        'Back 15 seconds',
        'Forward 30 seconds',
        'Previous episode',
        'Next episode',
        'Player only mode',
      ]) {
        expect(menu.item(label).onSelected, isNull, reason: label);
      }
      player.emit(PlaybackState(podcast: alpha, episode: alpha.episodes.first));
      await tester.pumpAndSettle();
      expect(menu.item('Play/Pause').onSelected, isNotNull);
      expect(menu.item('Next episode').onSelected, isNull);
    });

    testWidgets('Player only mode enters and leaves the mode', (tester) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Player only mode'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerOnlyView), findsOneWidget);
      select(menu.item('Player only mode'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerOnlyView), findsNothing);
    });
  });

  group('go and file items', () {
    testWidgets('Go items show their tab', (tester) async {
      final (:menu, :player) = await open(tester);
      for (final (label, tab) in [
        ('Library', ShellTab.library),
        ('Up Next', ShellTab.upNext),
        ('You', ShellTab.you),
        ('Search', ShellTab.search),
        ('Home', ShellTab.home),
      ]) {
        select(menu.item(label));
        await tester.pumpAndSettle();
        expect(selectedTab(tester), tab.index, reason: label);
      }
      select(menu.item('Up Next'));
      await tester.pumpAndSettle();
      expect(find.byType(QueueScreen), findsOneWidget);
    });

    testWidgets('Find shows Search with the top bar field focused', (
      tester,
    ) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Find'));
      await tester.pumpAndSettle();
      expect(selectedTab(tester), ShellTab.search.index);
      // macOS has the unified title bar: its field is the search field.
      final field = find.descendant(
        of: find.byKey(const ValueKey('top-bar-search')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    });

    testWidgets('Settings… opens Settings', (tester) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Settings…'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('Export OPML… without subscriptions says so', (tester) async {
      final (:menu, :player) = await open(tester, subscribed: false);
      select(menu.item('Export OPML…'));
      await tester.pumpAndSettle();
      expect(find.text('You have no subscriptions to export yet.'), findsOne);
    });

    testWidgets('Import OPML… asks for a file', (tester) async {
      final picker = FakeOpmlFilePicker();
      final (:menu, :player) = await open(tester, picker: picker);
      select(menu.item('Import OPML…'));
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
    });
  });

  group('typing', () {
    testWidgets('the bare-key items do nothing while a text field has focus', (
      tester,
    ) async {
      final queue = FakeQueueRepository([(alpha, alpha.episodes.last)]);
      final (:menu, :player) = await open(tester, queue: queue);
      select(menu.item('Find'));
      await tester.pumpAndSettle();
      // The field is focused: type, including a space.
      await tester.enterText(find.byType(EditableText).first, 'a b');
      await tester.pump();
      expect(find.text('a b'), findsOneWidget);
      // The platform would run the item for Space, arrows and Cmd+arrows only
      // if the framework did not take the key: even then, nothing happens.
      for (final label in [
        'Play/Pause',
        'Back 15 seconds',
        'Forward 30 seconds',
        'Previous episode',
        'Next episode',
      ]) {
        menu.item(label).onSelected!();
      }
      await tester.pumpAndSettle();
      expect(player.resumeCalls, 0);
      expect(player.pauseCalls, 0);
      expect(player.seekCalls, isEmpty);
      expect(player.playCalls, isEmpty);
      // Focus leaves the field: Space works again.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      select(menu.item('Play/Pause'));
      expect(player.resumeCalls, 1);
    });

    testWidgets('Space in a focused field types a space', (tester) async {
      final (:menu, :player) = await open(tester);
      select(menu.item('Find'));
      await tester.pumpAndSettle();
      final field = find.byType(EditableText).first;
      await tester.showKeyboard(field);
      tester.testTextInput.enterText('a');
      await tester.pump();
      tester.testTextInput.enterText('a ');
      await tester.pump();
      expect(find.text('a '), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.resumeCalls, 0);
      expect(player.pauseCalls, 0);
    });
  });
}
