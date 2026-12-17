import 'dart:async';

import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:blackholecast/ui/search/search_rows.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_search_repository.dart';
import 'search_panel_test.dart' as harness;

void main() {
  testWidgets('a directory reply does not steal the selected episode', (
    tester,
  ) async {
    final gate = Completer<void>();
    final directory = FakeSearchRepository([resultOf('Zeta')])
      ..gate = gate.future;
    await harness.pump(
      tester,
      service: harness.serviceOf(directory: directory),
    );
    await tester.tap(harness.barField);
    await tester.enterText(harness.barField, 'alpha');
    await tester.pump();
    await tester.pump();
    await tester.pump(harness.debounce);
    expect(directory.queries, ['alpha']);
    expect(find.text('Zeta'), findsNothing);

    SearchHitRow? selection() => tester
        .widgetList<SearchHitRow>(
          find.descendant(
            of: harness.panel,
            matching: find.byType(SearchHitRow),
          ),
        )
        .where((row) => row.highlighted)
        .singleOrNull;

    for (var i = 0; i < 4 && selection()?.title != 'Alpha story 1'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(selection()?.title, 'Alpha story 1');
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Zeta'), findsOneWidget);
    final selectionAfterReply = selection()?.title;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.byType(EpisodeDetailScreen),
      findsOneWidget,
      reason:
          'highlight after reply: $selectionAfterReply; '
          'preview count: ${find.byType(PodcastPreviewScreen).evaluate().length}',
    );
  });

  testWidgets('a highlighted row that disappears gives way to the one before', (
    tester,
  ) async {
    await harness.pump(tester);
    await tester.tap(harness.barField);
    await tester.enterText(harness.barField, 'alpha');
    await tester.pump();
    await tester.pump(harness.debounce);
    await tester.pumpAndSettle();

    List<String> highlighted() => [
      for (final row in tester.widgetList<SearchHitRow>(
        find.descendant(of: harness.panel, matching: find.byType(SearchHitRow)),
      ))
        if (row.highlighted) row.title,
    ];

    final bookmark = find.byKey(const ValueKey('panel-group-bookmarks'));
    expect(bookmark, findsOneWidget);
    // Podcast, Discover new, then the bookmark.
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(highlighted(), hasLength(1));
    final onBookmark = highlighted().single;
    // Podcasts has no bookmarks: the highlight moves to the row before it.
    await tester.tap(find.byKey(const ValueKey('search-filter-podcasts')));
    await tester.pumpAndSettle();
    expect(bookmark, findsNothing);
    expect(highlighted(), hasLength(1));
    expect(highlighted().single, isNot(onBookmark));
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });
}
