import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pump_app.dart' show episodeOf, podcastOf;

/// Podcasts the contract queues from; implementations must know them (the
/// drift one stores them first).
final contractAlpha = podcastOf(
  'Alpha',
  author: 'Ann',
  episodes: [episodeOf('a1'), episodeOf('a2'), episodeOf('a3')],
);
final contractBravo = podcastOf(
  'Bravo',
  episodes: [episodeOf('b1'), episodeOf('b2')],
);

/// Behavior every [QueueRepository] must have. [create] returns a repository
/// over an empty queue that knows [contractAlpha] and [contractBravo].
void queueRepositoryContract(
  Future<QueueRepository> Function(List<Podcast> podcasts) create,
) {
  late QueueRepository queue;
  late Episode a1, a2, a3, b1, b2;

  setUp(() async {
    queue = await create([contractAlpha, contractBravo]);
    [a1, a2, a3] = contractAlpha.episodes;
    [b1, b2] = contractBravo.episodes;
  });

  Future<List<String>> guids() async => [
    for (final e in await queue.watch().first) e.episode.guid,
  ];

  Future<void> seed() async {
    await queue.addLast(contractAlpha, a1);
    await queue.addLast(contractAlpha, a2);
    await queue.addLast(contractBravo, b1);
  }

  test('starts empty', () async {
    expect(await queue.watch().first, isEmpty);
    expect(await queue.takeFirst(), isNull);
  });

  test('addLast appends in order', () async {
    await seed();
    expect(await guids(), ['a1', 'a2', 'b1']);
  });

  test('playNext puts the episode first', () async {
    await seed();
    await queue.playNext(contractBravo, b2);
    expect(await guids(), ['b2', 'a1', 'a2', 'b1']);
  });

  test('entries carry the podcast and episode data', () async {
    await queue.addLast(contractAlpha, a1);
    final entry = (await queue.watch().first).single;
    expect(entry.podcast.title, 'Alpha');
    expect(entry.podcast.feedUrl, contractAlpha.feedUrl);
    expect(entry.podcast.episodes, isEmpty);
    expect(entry.episode.guid, 'a1');
    expect(entry.episode.title, 'a1');
    expect(entry.episode.enclosure.url, a1.enclosure.url);
  });

  test('re-adding with addLast moves the episode to the end', () async {
    await seed();
    await queue.addLast(contractAlpha, a1);
    expect(await guids(), ['a2', 'b1', 'a1']);
  });

  test('re-adding with playNext moves the episode to the front', () async {
    await seed();
    await queue.playNext(contractBravo, b1);
    expect(await guids(), ['b1', 'a1', 'a2']);
    await queue.playNext(contractBravo, b1);
    expect(await guids(), ['b1', 'a1', 'a2']);
  });

  test('the same guid in two podcasts is two entries', () async {
    final twin = podcastOf('Twin', episodes: [episodeOf('a1')]);
    final other = await create([contractAlpha, twin]);
    await other.addLast(contractAlpha, a1);
    await other.addLast(twin, twin.episodes.single);
    expect(await other.watch().first, hasLength(2));
  });

  test('a differently written feed URL is the same episode', () async {
    await queue.addLast(contractAlpha, a1);
    final loud = Podcast(
      feedUrl: Uri.parse('HTTPS://EXAMPLE.com:443/alpha.xml#frag'),
      title: 'Alpha',
    );
    await queue.addLast(loud, a1);
    expect(await guids(), ['a1']);
  });

  test('move reorders: forward, backward and no-op', () async {
    await seed();
    await queue.move(0, 2);
    expect(await guids(), ['a2', 'b1', 'a1']);
    await queue.move(2, 0);
    expect(await guids(), ['a1', 'a2', 'b1']);
    await queue.move(1, 1);
    expect(await guids(), ['a1', 'a2', 'b1']);
    await queue.move(0, 1);
    expect(await guids(), ['a2', 'a1', 'b1']);
  });

  test('move outside the queue throws and changes nothing', () async {
    await seed();
    await expectLater(queue.move(0, 3), throwsRangeError);
    await expectLater(queue.move(3, 0), throwsRangeError);
    await expectLater(queue.move(-1, 0), throwsRangeError);
    await expectLater(queue.move(0, -1), throwsRangeError);
    expect(await guids(), ['a1', 'a2', 'b1']);
  });

  test('remove takes one episode out; unknown ones are ignored', () async {
    await seed();
    await queue.remove(contractAlpha, a2);
    expect(await guids(), ['a1', 'b1']);
    await queue.remove(contractAlpha, a3);
    await queue.remove(contractAlpha, a2);
    expect(await guids(), ['a1', 'b1']);
  });

  test('clear empties the queue', () async {
    await seed();
    await queue.clear();
    expect(await guids(), isEmpty);
    await queue.clear();
    expect(await guids(), isEmpty);
  });

  test('takeFirst returns the first entry and removes it', () async {
    await seed();
    final first = await queue.takeFirst();
    expect(first!.episode.guid, 'a1');
    expect(first.podcast.title, 'Alpha');
    expect(await guids(), ['a2', 'b1']);
    expect((await queue.takeFirst())!.episode.guid, 'a2');
    expect((await queue.takeFirst())!.episode.guid, 'b1');
    expect(await queue.takeFirst(), isNull);
  });

  test('watch emits again after each change', () async {
    final seen = <List<String>>[];
    final sub = queue.watch().listen(
      (entries) => seen.add([for (final e in entries) e.episode.guid]),
    );
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await queue.addLast(contractAlpha, a1);
    await pumpEventQueue();
    await queue.playNext(contractAlpha, a2);
    await pumpEventQueue();
    expect(seen.first, isEmpty);
    expect(seen.last, ['a2', 'a1']);
  });
}
