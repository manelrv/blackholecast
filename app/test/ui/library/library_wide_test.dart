import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final _podcasts = <Podcast>[
  for (final t in ['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo', 'Foxtrot'])
    podcastOf(t),
];

Future<void> _open(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1100);
  addTearDown(tester.view.reset);
  await pumpApp(tester, FakePodcastRepository(_podcasts));
  await openTab(tester, ShellTab.library);
}

void main() {
  testWidgets('a very wide window shows more covers, not giant ones', (
    tester,
  ) async {
    await _open(tester, 2000);
    final cover = tester.getSize(libraryPodcast('Alpha'));
    expect(cover.width, lessThanOrEqualTo(180));
    // The view selector does not stretch across the whole window.
    expect(
      tester.getSize(find.byKey(const ValueKey('library-view'))).width,
      lessThanOrEqualTo(480),
    );
  });

  testWidgets('a phone keeps three columns', (tester) async {
    await _open(tester, 390);
    final a = tester.getRect(libraryPodcast('Alpha'));
    final c = tester.getRect(libraryPodcast('Charlie'));
    // Alpha, Bravo, Charlie on the first row.
    expect((a.top - c.top).abs(), lessThan(1));
    expect(a.width, greaterThan(90));
  });
}
