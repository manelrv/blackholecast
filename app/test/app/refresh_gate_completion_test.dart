import 'dart:async';

import 'package:blackholecast/app/refresh_on_resume.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';

/// A repository whose subscriptions stream the test drives.
class _GatedRepository extends FakePodcastRepository {
  final stream = StreamController<List<Podcast>>.broadcast();

  @override
  Stream<List<Podcast>> watchSubscriptions() => stream.stream;
}

void main() {
  late _GatedRepository repo;

  Future<void> pumpStart(WidgetTester tester) async {
    repo = _GatedRepository();
    addTearDown(() {
      if (!repo.stream.isClosed) unawaited(repo.stream.close());
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          podcastRepositoryProvider.overrideWithValue(repo),
          feedRefreshControllerProvider.overrideWithValue(
            FeedRefreshController(repo, clock: DateTime.now),
          ),
        ],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: RefreshOnResume(child: SizedBox()),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  testWidgets('the start refresh waits while the stream is silent and open', (
    tester,
  ) async {
    await pumpStart(tester);
    await flush(tester);
    expect(repo.refreshAllCalls, 0);
  });

  testWidgets('the start refresh goes once the stream has data', (
    tester,
  ) async {
    await pumpStart(tester);
    repo.stream.add(const []);
    await flush(tester);
    expect(repo.refreshAllCalls, 1);
  });

  testWidgets('the start refresh goes when the stream closes without data or '
      'error', (tester) async {
    await pumpStart(tester);
    unawaited(repo.stream.close());
    await flush(tester);
    expect(repo.refreshAllCalls, 1);
  });
}
