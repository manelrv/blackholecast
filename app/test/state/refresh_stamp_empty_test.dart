import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_refresh_stamp_store.dart';

/// The persisted marker means "feeds were refreshed": a run that fetched
/// nothing (empty library, every feed skipped) must not postpone the next
/// start's refresh.
void main() {
  late FakePodcastRepository repository;
  late FakeRefreshStampStore stamp;
  late DateTime now;

  FeedRefreshController start() =>
      FeedRefreshController(repository, clock: () => now, stampStore: stamp);

  setUp(() {
    repository = FakePodcastRepository();
    stamp = FakeRefreshStampStore();
    now = DateTime.utc(2026, 3, 1, 12);
  });

  test('a refresh that attempted no feed stores no marker', () async {
    repository.refreshAllResult = const RefreshSummary(
      newEpisodes: [],
      failed: 0,
      attempted: 0,
    );
    await start().refreshAll(onlyIfStale: true);
    await pumpEventQueue();
    expect(stamp.value, isNull);

    // The next start (a library that has feeds now) refreshes.
    now = now.add(const Duration(minutes: 1));
    await start().refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 2);
  });

  test('a refresh that fetched a feed stores the marker', () async {
    repository.refreshAllResult = const RefreshSummary(
      newEpisodes: [],
      failed: 0,
      attempted: 3,
    );
    await start().refreshAll(onlyIfStale: true);
    await pumpEventQueue();
    expect(stamp.value, now);
  });
}
