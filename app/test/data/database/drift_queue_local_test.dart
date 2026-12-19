import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_rows.dart';
import '../../support/sync_device.dart';
import '../../support/fake_sync_server.dart';

/// S7 and S4 of `odd/tasks/i42-local-audio.md`: files of My files queue next
/// to episodes, in order, on the device only.
void main() {
  late FakeSyncServer server;
  late SyncDevice d;
  late DriftQueueRepository queue;
  late DriftLocalFileLibrary library;
  Future<Directory> folder() async => Directory(fakeLocalFilesDirectory);
  late LocalFile a;
  late LocalFile b;

  final feed = Uri.parse('https://a.example.com/feed');

  setUp(() async {
    server = FakeSyncServer(clock: () => d.now);
    d = SyncDevice(server);
    queue = DriftQueueRepository(d.db, clock: () => d.now, directory: folder);
    library = DriftLocalFileLibrary(d.db, directory: folder);
    a = await insertLocalFile(d.db, 'aaaa', title: 'Lecture');
    b = await insertLocalFile(d.db, 'bbbb', title: 'Note', cover: true);
    await d.podcasts.subscribe(feed);
  });

  Future<List<String>> guids() async => [
    for (final e in await queue.watch().first) e.episode.guid,
  ];

  test('local items queue next to episodes and show in order', () async {
    final p = (await d.podcasts.watchSubscriptions().first).single;
    await queue.addLast(p, p.episodes[0]);
    await queue.addLast(a.podcast, a.episode);
    await queue.addLast(p, p.episodes[1]);
    await queue.playNext(b.podcast, b.episode);
    expect(await guids(), ['bbbb', 'g1', 'aaaa', 'g2']);
    final entry = (await queue.watch().first).first;
    expect(entry.podcast.feedUrl, localFilesFeedUrl);
    expect(entry.episode.title, 'Note');
    expect(
      entry.episode.imageUrl,
      Uri.file('$fakeLocalFilesDirectory/bbbb.cover.jpg'),
    );
  });

  test('takeFirst hands a local item over and removes it; remove and move '
      'work on it', () async {
    final p = (await d.podcasts.watchSubscriptions().first).single;
    await queue.addLast(a.podcast, a.episode);
    await queue.addLast(p, p.episodes[0]);
    await queue.addLast(b.podcast, b.episode);
    await queue.move(2, 0);
    expect(await guids(), ['bbbb', 'aaaa', 'g1']);
    await queue.remove(a.podcast, a.episode);
    expect(await guids(), ['bbbb', 'g1']);
    final first = await queue.takeFirst();
    expect(first!.episode.guid, 'bbbb');
    expect(await guids(), ['g1']);
  });

  test('a file that is not stored cannot be queued', () async {
    final ghost = LocalFile(
      id: 'gone',
      title: 'Ghost',
      path: '/x',
      originalName: 'x.mp3',
      sizeBytes: 1,
      mimeType: 'audio/mpeg',
      addedAt: DateTime.utc(2026),
    );
    await queue.addLast(ghost.podcast, ghost.episode);
    expect(await guids(), isEmpty);
    expect(await d.db.select(d.db.queueItems).get(), isEmpty);
  });

  test('a local entry leaves no outbox entry and no queue stamp, while a '
      'normal episode still does', () async {
    final p = (await d.podcasts.watchSubscriptions().first).single;
    await d.sync(); // binds the account; nothing pending
    await queue.addLast(a.podcast, a.episode);
    await queue.playNext(b.podcast, b.episode);
    await queue.move(0, 1);
    await queue.remove(b.podcast, b.episode);
    expect(await d.outbox(), isEmpty);
    expect(await d.db.select(d.db.queueMeta).get(), isEmpty);

    await queue.addLast(p, p.episodes[0]);
    expect(await d.outbox(), contains((SyncKind.queue, '')));
    final stamp = (await d.db.select(d.db.queueMeta).getSingle()).updatedAt;

    // Adding and moving only files changes nothing that is sent.
    await d.sync();
    d.now = d.now.add(const Duration(minutes: 1));
    await queue.addLast(b.podcast, b.episode);
    await queue.move(2, 0); // the file b, to the front
    expect(await d.outbox(), isEmpty);
    expect((await d.db.select(d.db.queueMeta).getSingle()).updatedAt, stamp);
  });

  test('deleting a file removes it from the queue and keeps the rest in '
      'order', () async {
    final p = (await d.podcasts.watchSubscriptions().first).single;
    await queue.addLast(p, p.episodes[0]);
    await queue.addLast(a.podcast, a.episode);
    await queue.addLast(p, p.episodes[1]);
    await library.delete('aaaa');
    expect(await guids(), ['g1', 'g2']);
    expect(
      [for (final r in await d.db.select(d.db.queueItems).get()) r.position],
      [0, 1],
    );
  });

  test('the advancer plays episodes and files in queue order', () async {
    final p = (await d.podcasts.watchSubscriptions().first).single;
    final player = FakeEpisodePlayer();
    final sleep = SleepTimer(player, flush: () async {});
    final advancer = QueueAdvancer(
      player: player,
      queue: queue,
      settings: FakePlaybackSettingsRepository(),
      sleepTimer: sleep,
      podcasts: FakePodcastRepository.new,
      states: FakeEpisodeStateRepository.new,
    );
    addTearDown(() async {
      await advancer.dispose();
      await sleep.dispose();
    });
    await queue.addLast(a.podcast, a.episode);
    await queue.addLast(p, p.episodes[1]);
    await queue.addLast(b.podcast, b.episode);
    await pumpEventQueue();
    expect(advancer.hasNext, isTrue);

    await player.play(p, p.episodes[0]);
    for (var i = 0; i < 3; i++) {
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
    }
    expect(
      [for (final (_, e) in player.playCalls) e.guid],
      ['g1', 'aaaa', 'g2', 'bbbb'],
    );
    expect(player.playCalls[1].$1.feedUrl, localFilesFeedUrl);
    expect(await guids(), isEmpty);
  });
}
