import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/home/home_screen.dart';
import 'package:blackholecast/ui/lists/smart_list_editor_screen.dart';
import 'package:blackholecast/ui/lists/smart_list_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/pump_app.dart';
import 'lists_support.dart';

SmartList _all() => listOf(name: 'Morning');

void main() {
  testWidgets(
    'the header has name, count and total time; rows name the podcast',
    (tester) async {
      await openHomeWith(tester, lists: [_all()]);
      await openListScreen(tester);

      expect(find.text('Morning'), findsOneWidget);
      expect(find.text('3 episodes · 1 h 30 min'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('smart-list-screen-marker')),
        findsOneWidget,
      );
      // Newest first: A1 (24 Nov), B1 (22 Nov), A2 (20 Nov).
      final a1 = tester.getTopLeft(find.text('A1')).dy;
      final b1 = tester.getTopLeft(find.text('B1')).dy;
      final a2 = tester.getTopLeft(find.text('A2')).dy;
      expect(a1, lessThan(b1));
      expect(b1, lessThan(a2));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-list-episode-A1')),
          matching: find.text('Alpha'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-list-episode-B1')),
          matching: find.text('Bravo'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('an open date-filtered list drops an expired episode', (
    tester,
  ) async {
    // Published 24 Nov 00:00: 23 h 59 min old before midnight (within 1 day),
    // 24 h 1 min after.
    final daily = podcastOf(
      'Daily',
      episodes: [episodeOf('D1', publishedAt: DateTime(2026, 11, 24))],
    );
    var clock = DateTime(2026, 11, 24, 23, 59);
    await openHomeWith(
      tester,
      podcasts: [daily],
      lists: [
        listOf(definition: const SmartListDefinition(publishedWithinDays: 1)),
      ],
      clock: () => clock,
      overrides: [homeClockProvider.overrideWithValue(() => clock)],
    );
    await openListScreen(tester);
    expect(find.text('D1'), findsOneWidget);

    clock = DateTime(2026, 11, 25, 0, 1);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();

    expect(find.text('D1'), findsNothing);
  });

  testWidgets('an empty list says so and cannot play', (tester) async {
    await openHomeWith(
      tester,
      lists: [
        listOf(
          definition: const SmartListDefinition(
            states: [SmartListState.played],
          ),
        ),
      ],
    );
    await openListScreen(tester);

    expect(find.text('No episodes match this list right now.'), findsOneWidget);
    expect(find.text('0 episodes'), findsOneWidget);
    final play = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(play.onPressed, isNull);
  });

  testWidgets(
    'Play all with an empty queue loads the list and plays the first',
    (tester) async {
      final setup = await openHomeWith(tester, lists: [_all()]);
      await openListScreen(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Play all'));
      await tester.pumpAndSettle();

      expect(find.text('Replace Up Next with this list?'), findsNothing);
      expect(setup.player.playCalls.map((c) => c.$2.guid), ['A1']);
      expect(setup.queue.current.map((e) => e.episode.guid), ['B1', 'A2']);
    },
  );

  testWidgets('Play all with a queue asks first, then replaces it in order', (
    tester,
  ) async {
    final setup = await openHomeWith(
      tester,
      lists: [_all()],
      queued: [(alpha, alpha.episodes[1]), (bravo, bravo.episodes[0])],
    );
    // Queue before: A2, B1.
    await openListScreen(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Play all'));
    await tester.pumpAndSettle();
    expect(find.text('Replace Up Next with this list?'), findsOneWidget);
    expect(find.text('2 queued episodes will be removed.'), findsOneWidget);

    // Cancel changes nothing.
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(setup.player.playCalls, isEmpty);
    expect(setup.queue.writes, isEmpty);

    await tester.tap(find.widgetWithText(FilledButton, 'Play all'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Replace'));
    await tester.pumpAndSettle();

    expect(setup.player.playCalls.map((c) => c.$2.guid), ['A1']);
    expect(setup.queue.current.map((e) => e.episode.guid), ['B1', 'A2']);
  });

  testWidgets('Edit opens the editor on this list', (tester) async {
    await openHomeWith(tester, lists: [_all()]);
    await openListScreen(tester);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();

    expect(find.byType(SmartListEditorScreen), findsOneWidget);
    expect(find.text('Edit list'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('smart-list-name')))
          .controller!
          .text,
      'Morning',
    );
  });

  testWidgets('Delete asks first; confirming removes the list and goes back', (
    tester,
  ) async {
    final setup = await openHomeWith(tester, lists: [_all()]);
    await openListScreen(tester);

    await tester.tap(find.byKey(const ValueKey('smart-list-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete list'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this list?'), findsOneWidget);
    expect(find.textContaining('“Morning” will be deleted'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(setup.lists.writes, isEmpty);
    expect(find.byType(SmartListScreen), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('smart-list-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete list'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(setup.lists.writes, ['delete']);
    expect(find.byType(SmartListScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('smart-list-$listId')), findsNothing);
  });

  testWidgets('swiping a row archives the episode and it leaves the list', (
    tester,
  ) async {
    final setup = await openHomeWith(tester, lists: [_all()]);
    await openListScreen(tester);

    await tester.drag(
      find.byKey(const ValueKey('smart-list-episode-A1')),
      const Offset(-600, 0),
    );
    await tester.pumpAndSettle();

    expect(setup.states.archiveCalls, hasLength(1));
    expect(find.byKey(const ValueKey('smart-list-episode-A1')), findsNothing);
    expect(find.text('2 episodes · 1 h'), findsOneWidget);
  });
}
