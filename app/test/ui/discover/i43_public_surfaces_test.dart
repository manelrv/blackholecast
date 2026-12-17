import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discover_ranking.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/search/search_rows.dart';
import 'package:blackholecast/ui/shell/discover_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';
import '../shell/search_panel_test.dart' as desktop;

final _subscription = Podcast(
  feedUrl: Uri.parse('https://shows.example.com/followed.xml'),
  title: 'Subscribed show',
);

DiscoverPodcast _listing(String path, String title) =>
    DiscoverPodcast(feedUrl: Uri.parse('https://$path'), title: title);

DiscoverState _fixture({bool desktopOverlap = false}) {
  final followed = _listing('SHOWS.example.com:443/followed.xml', 'Hidden');
  return DiscoverState(
    opened: true,
    hasSubscriptions: true,
    forYou: [
      for (final listing in [
        followed,
        _listing('shows.example.com/f1.xml', 'F1'),
        _listing('SHOWS.example.com:443/f1.xml', 'F1 duplicate'),
        _listing('shows.example.com/f2.xml', 'F2'),
        _listing('shows.example.com/f3.xml', 'F3'),
      ])
        ForYouEntry(listing, RecommendedBy(_subscription)),
    ],
    trending: Cached([
      followed,
      if (desktopOverlap)
        _listing('shows.example.com/f1.xml#directory', 'Cross-shelf duplicate'),
      _listing('shows.example.com/t1.xml', 'T1'),
      _listing('SHOWS.example.com:443/t1.xml', 'T1 duplicate'),
      _listing('shows.example.com/t2.xml', 'T2'),
      _listing('shows.example.com/t3.xml', 'T3'),
    ], DateTime.utc(2026)),
    newShows: Cached([
      followed,
      _listing('shows.example.com/n1.xml', 'N1'),
      _listing('SHOWS.example.com:443/n1.xml', 'N1 duplicate'),
      _listing('shows.example.com/n2.xml', 'N2'),
    ], DateTime.utc(2026)),
  );
}

class _SeededDiscover extends DiscoverController {
  _SeededDiscover(this.fixture);
  final DiscoverState fixture;

  @override
  DiscoverState build() => fixture;

  @override
  Future<void> open() async {}
}

const _desktopTitles = ['F1', 'F2', 'F3', 'T1', 'T2', 'T3'];

void main() {
  test('I43: filter both panel shelves before taking three rows each', () {
    final rows = DiscoverPanelRows.of(_fixture(desktopOverlap: true), {
      _subscription.feedUrl,
    });
    expect(rows.forYou, hasLength(3));
    expect(rows.trending, hasLength(3));
    expect([for (final p in rows.podcasts) p.title], _desktopTitles);
  });

  testWidgets('I43: arrows reach every distinct desktop panel row', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1300, 900);
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      FakePodcastRepository([_subscription]),
      overrides: [
        platformServicesProvider.overrideWithValue(desktop.withBar),
        desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
        discoverControllerProvider.overrideWith(
          () => _SeededDiscover(_fixture(desktopOverlap: true)),
        ),
      ],
    );
    await tester.tap(desktop.barField);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final rows = find.descendant(
      of: desktop.discoverPanel,
      matching: find.byType(SearchHitRow),
    );
    expect(
      tester.widgetList<SearchHitRow>(rows).map((r) => r.title),
      _desktopTitles,
    );
    for (final title in _desktopTitles) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester
            .widgetList<SearchHitRow>(rows)
            .where((r) => r.highlighted)
            .map((r) => r.title),
        [title],
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('I43: phone Search keeps the first listing in each shelf', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      FakePodcastRepository([_subscription]),
      tab: ShellTab.search,
      overrides: [
        discoverControllerProvider.overrideWith(
          () => _SeededDiscover(_fixture()),
        ),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('discover-shelves')), findsOneWidget);
    for (final title in [..._desktopTitles, 'N1', 'N2']) {
      expect(find.text(title), findsOneWidget);
    }
    for (final title in [
      'Hidden',
      'F1 duplicate',
      'T1 duplicate',
      'N1 duplicate',
    ]) {
      expect(find.text(title), findsNothing);
    }
  });
}
