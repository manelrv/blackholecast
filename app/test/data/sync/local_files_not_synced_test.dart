import 'dart:convert';

import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/local_file_rows.dart';
import '../../support/sync_device.dart';

/// S4 of `odd/tasks/i42-local-audio.md`: My files, their progress, plays and
/// listening time never leave the device. A normal episode next to them still
/// syncs (the previous behaviour holds).
void main() {
  late FakeSyncServer server;
  late SyncDevice d;

  final feed = Uri.parse('https://a.example.com/feed');
  final local = Podcast(feedUrl: localFilesFeedUrl, title: 'Disc');
  final podcast = Podcast(feedUrl: feed, title: 'Alpha');
  Episode episode(String guid) => Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://a.example.com/$guid.mp3')),
  );
  const day = '2026-05-01';

  setUp(() {
    server = FakeSyncServer(clock: () => d.now);
    d = SyncDevice(server);
  });

  /// Everything the app records while a file of My files plays.
  Future<void> listenToLocalFile() async {
    final e = episode('0123456789abcdef0123456789abcdef');
    // The history writes nothing for a file that is not stored.
    if ((await d.db.select(d.db.localFiles).get()).isEmpty) {
      await insertLocalFile(d.db, e.guid);
    }
    await d.states.savePosition(
      localFilesFeedUrl,
      e.guid,
      const Duration(seconds: 30),
    );
    await d.states.markPlayed(localFilesFeedUrl, 'other');
    await d.states.archive(localFilesFeedUrl, e.guid);
    await d.history.record(local, e);
    await d.stats.add([
      StatsIncrement(
        day: day,
        feedUrl: localFilesFeedUrl,
        listened: const Duration(minutes: 5),
      ),
    ]);
  }

  Future<void> listenToNormalEpisode() async {
    await d.states.savePosition(feed, 'g1', const Duration(seconds: 30));
    await d.history.record(podcast, episode('g1'));
    await d.stats.add([
      StatsIncrement(
        day: day,
        feedUrl: feed,
        listened: const Duration(minutes: 5),
      ),
    ]);
  }

  bool mentionsLocal(Object? json) =>
      jsonEncode(json).contains('blackholecast-local');

  Future<void> expectNothingLocalWasSent() async {
    expect(server.requests, isNotEmpty);
    for (final request in server.requests) {
      expect(mentionsLocal(request), isFalse, reason: 'request: $request');
    }
  }

  test('listening to a local file queues nothing and a normal episode queues '
      'its entries', () async {
    await d.sync(); // binds the account; nothing to send yet
    await listenToLocalFile();
    expect(await d.outbox(), isEmpty);

    await listenToNormalEpisode();
    final queued = await d.outbox();
    expect(
      queued,
      contains((SyncKind.episodeState, episodeStateKey(feed.toString(), 'g1'))),
    );
    expect(
      queued,
      contains((SyncKind.history, episodeStateKey(feed.toString(), 'g1'))),
    );
    expect(queued.map((q) => q.$1), contains(SyncKind.listeningStats));
    expect(queued.any((q) => q.$2.contains('blackholecast-local')), isFalse);

    await d.sync();
    await expectNothingLocalWasSent();
    expect(server.history('u1', feed.toString(), 'g1'), isNotNull);
    expect(await d.outbox(), isEmpty);
  });

  test('the first full snapshot of an account leaves local rows out and '
      'sends the normal ones', () async {
    await listenToLocalFile();
    await listenToNormalEpisode();

    await d.sync();

    await expectNothingLocalWasSent();
    expect(
      d.engine.lastDroppedCounts,
      isEmpty,
      reason: 'never queued, not queued and then dropped as unsendable',
    );
    expect(server.history('u1', feed.toString(), 'g1'), isNotNull);
    expect(server.requests.map(jsonEncode).join(), contains('Episode g1'));
    expect(await d.outbox(), isEmpty);
  });

  test('clearing the history does not queue the local entries', () async {
    await d.sync();
    await listenToLocalFile();

    expect(await d.history.clear(), 1);

    expect(await d.outbox(), isEmpty);
    await d.sync();
    await expectNothingLocalWasSent();
  });

  test('the rule reads the feed URL of every kind whose key holds one', () {
    const local = localFilesFeedUrlText;
    for (final kind in [
      SyncKind.subscription,
      SyncKind.podcastSettings,
      SyncKind.podcastFolder,
      SyncKind.episodeSort,
    ]) {
      expect(isLocalOnlySyncItem(kind, local), isTrue, reason: kind);
      expect(isLocalOnlySyncItem(kind, feed.toString()), isFalse, reason: kind);
    }
    for (final kind in [
      SyncKind.episodeState,
      SyncKind.history,
      SyncKind.episodeArchive,
    ]) {
      expect(isLocalOnlySyncItem(kind, episodeStateKey(local, 'g')), isTrue);
      expect(isLocalOnlySyncItem(kind, episodeStateKey('$feed', 'g')), isFalse);
    }
    expect(
      isLocalOnlySyncItem(SyncKind.listeningStats, statsKey(day, local, 'dev')),
      isTrue,
    );
    expect(
      isLocalOnlySyncItem(
        SyncKind.listeningStats,
        statsKey(day, '$feed', 'dev'),
      ),
      isFalse,
    );
    expect(isLocalOnlySyncItem(SyncKind.queue, ''), isFalse);
    expect(isLocalOnlySyncItem(SyncKind.setting, 'playback_speed'), isFalse);
  });

  test(
    'folders refuse a local file, and a local file that is not stored is not '
    'queued (bookmarks and the queue entries of stored files are in '
    'local_bookmark_sync_test and local_queue_sync_test)',
    () async {
      final e = episode('0123456789abcdef0123456789abcdef');
      // Folders refuse a feed URL that is not http(s).
      await expectLater(
        d.folders.setFolder(localFilesFeedUrl, null),
        throwsA(anything),
      );
      // The queue only holds stored items, and this file has no row.
      await d.queue.addLast(local, e);
      await d.queue.playNext(local, e);
      expect(await d.outbox(), isEmpty);
      expect(await d.queue.watch().first, isEmpty);
    },
  );
}
