import 'dart:async';

import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';

import 'package:blackholecast/ui/my_files/my_files_screen.dart';


void main() {
  testWidgets('a delayed state snapshot does not discard an open group', (
    tester,
  ) async {
    final states = StreamController<Map<String, EpisodeState>>();
    // Not awaited: with no listener left (the screen is gone) a close() never
    // completes, which is what hung the first version of this test.
    addTearDown(() => unawaited(states.close()));
    final store = MemoryMyFilesViewStore(
      const MyFilesView(
        group: LocalFileGroupBy.status,
        expanded: {
          LocalFileGroupBy.status: {'inProgress'},
        },
      ),
    );
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: FakeLocalFileLibrary([
        localFileOf('a', duration: const Duration(minutes: 2)),
      ]),
      myFilesViewStore: store,
      overrides: [
        episodeStatesProvider(localFilesFeedUrl)
            .overrideWith((ref) => states.stream),
      ],
    );
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const MyFilesScreen()));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Nothing is forgotten while the states have not arrived.
    expect(store.view.expanded[LocalFileGroupBy.status], {'inProgress'});

    states.add({'a': const EpisodeState(position: Duration(seconds: 9))});
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(store.view.expanded[LocalFileGroupBy.status], {'inProgress'});
    expect(find.byKey(const ValueKey('my-file-a')), findsOneWidget);
  });
}
