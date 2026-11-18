import 'dart:convert';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/library/in_memory_podcast_repository.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String feedXml(String title, {String episodes = '1'}) {
  final items = [
    for (var i = 0; i < int.parse(episodes); i++)
      '<item><title>Ep $i</title><guid>g$i</guid>'
          '<enclosure url="https://cdn.example.com/$i.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0"><channel>'
      '<title>$title</title>$items</channel></rss>';
}

void main() {
  late Map<String, http.Response> responses;
  late List<http.BaseRequest> requests;
  late InMemoryPodcastRepository repository;

  setUp(() {
    requests = [];
    responses = {};
    final client = MockClient((request) async {
      requests.add(request);
      return responses[normalizeFeedUrl(request.url).toString()] ??
          http.Response('', 404);
    });
    repository = InMemoryPodcastRepository(
      FeedFetcher(client: client, userAgent: 'test'),
    );
  });

  http.Response xml(String title, {String episodes = '1'}) => http.Response(
    feedXml(title, episodes: episodes),
    200,
    headers: {'content-type': 'application/rss+xml'},
  );

  Future<List<String>> titles() async =>
      (await repository.watchSubscriptions().first)
          .map((p) => p.title)
          .toList();

  test('watch emits an empty list on listen', () async {
    expect(await repository.watchSubscriptions().first, isEmpty);
  });

  test('subscribe stores the podcast and returns it', () async {
    responses['https://a.example.com/feed'] = xml('Alpha');
    final podcast = await repository.subscribe(
      Uri.parse('https://a.example.com/feed'),
    );
    expect(podcast.title, 'Alpha');
    expect(await titles(), ['Alpha']);
  });

  test('re-subscribe replaces the stored podcast without duplicates', () async {
    responses['https://a.example.com/feed'] = xml('Alpha');
    await repository.subscribe(Uri.parse('https://a.example.com/feed'));
    responses['https://a.example.com/feed'] = xml('Alpha v2', episodes: '3');
    // Same feed written differently: normalization makes it the same key.
    await repository.subscribe(Uri.parse('HTTPS://A.Example.com:443/feed#x'));

    final list = await repository.watchSubscriptions().first;
    expect(list, hasLength(1));
    expect(list.single.title, 'Alpha v2');
    expect(list.single.episodes, hasLength(3));
  });

  test(
    'unsubscribe removes by normalized URL; unknown URL is a no-op',
    () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(Uri.parse('https://a.example.com/feed'));

      await repository.unsubscribe(Uri.parse('https://other.example.com/x'));
      expect(await titles(), ['Alpha']);

      await repository.unsubscribe(Uri.parse('https://A.example.com:443/feed'));
      expect(await titles(), isEmpty);
    },
  );

  test('watch emits current list on listen and after every change, '
      'ordered by title ignoring case', () async {
    responses['https://a.example.com/1'] = xml('banana');
    responses['https://a.example.com/2'] = xml('Apple');
    responses['https://a.example.com/3'] = xml('cherry');
    await repository.subscribe(Uri.parse('https://a.example.com/1'));

    final emissions = <List<String>>[];
    final sub = repository.watchSubscriptions().listen(
      (l) => emissions.add([for (final p in l) p.title]),
    );
    await pumpEventQueue();
    await repository.subscribe(Uri.parse('https://a.example.com/2'));
    await repository.subscribe(Uri.parse('https://a.example.com/3'));
    await repository.unsubscribe(Uri.parse('https://a.example.com/1'));
    await pumpEventQueue();
    await sub.cancel();

    expect(emissions, [
      ['banana'],
      ['Apple', 'banana'],
      ['Apple', 'banana', 'cherry'],
      ['Apple', 'cherry'],
    ]);
  });

  test('a second listener also gets the current list first', () async {
    responses['https://a.example.com/1'] = xml('One');
    await repository.subscribe(Uri.parse('https://a.example.com/1'));
    expect(await titles(), ['One']);
    expect(await titles(), ['One']);
  });

  test('FeedFetchException propagates and leaves the list unchanged', () async {
    responses['https://a.example.com/1'] = xml('One');
    await repository.subscribe(Uri.parse('https://a.example.com/1'));

    final emissions = <int>[];
    final sub = repository.watchSubscriptions().listen(
      (l) => emissions.add(l.length),
    );
    await pumpEventQueue();

    await expectLater(
      repository.subscribe(Uri.parse('https://a.example.com/missing')),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.notFound,
        ),
      ),
    );
    // Failed re-subscribe keeps the previous copy.
    responses['https://a.example.com/1'] = http.Response('<html/>', 200);
    await expectLater(
      repository.subscribe(Uri.parse('https://a.example.com/1')),
      throwsA(isA<FeedFetchException>()),
    );
    await pumpEventQueue();
    await sub.cancel();

    expect(emissions, [1]);
    expect(await titles(), ['One']);
  });

  test('credentials are sent to the fetcher', () async {
    responses['https://a.example.com/p'] = xml('Private');
    await repository.subscribe(
      Uri.parse('https://a.example.com/p'),
      credentials: const FeedCredentials(username: 'u', password: 'p'),
    );
    expect(
      requests.single.headers['Authorization'],
      'Basic ${base64.encode(utf8.encode('u:p'))}',
    );
  });

  test('subscribed podcast keeps the requested feed URL', () async {
    responses['https://a.example.com/feed'] = xml('Alpha');
    final podcast = await repository.subscribe(
      Uri.parse('https://u:p@a.example.com/feed'),
    );
    expect(podcast.feedUrl.toString(), 'https://a.example.com/feed');
  });
}
