import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String _feedXml(String title, List<String> guids) {
  final items = [
    for (final g in guids)
      '<item><title>Ep $g</title><guid>$g</guid>'
          '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0"><channel>'
      '<title>$title</title>$items</channel></rss>';
}

/// A database with two followed feeds and a repository over it.
Future<(AppDatabase, DriftPodcastRepository)> _library() async {
  final db = AppDatabase(NativeDatabase.memory());
  final feeds = {
    'https://a.example.com/feed': _feedXml('Alpha', ['a1', 'a2']),
    'https://b.example.com/feed': _feedXml('Bravo', ['b1']),
  };
  final client = MockClient((request) async {
    final body = feeds[request.url.toString()];
    return body == null
        ? http.Response('', 404)
        : http.Response(
            body,
            200,
            headers: {'content-type': 'application/rss+xml; charset=utf-8'},
          );
  });
  final repository = DriftPodcastRepository(
    db,
    FeedFetcher(client: client, userAgent: 'test'),
  );
  await repository.subscribe(Uri.parse('https://a.example.com/feed'));
  await repository.subscribe(Uri.parse('https://b.example.com/feed'));
  return (db, repository);
}

bool _sameEpisodes(List<Podcast> a, List<Podcast> b) {
  for (var i = 0; i < a.length; i++) {
    for (var e = 0; e < a[i].episodes.length; e++) {
      if (!identical(a[i].episodes[e], b[i].episodes[e])) return false;
    }
  }
  return true;
}

void main() {
  test('the episodes are held while a listener is open and released when the '
      'last one leaves', () async {
    final (db, repository) = await _library();
    addTearDown(db.close);
    final emissions = <List<Podcast>>[];
    final first = repository.watchSubscriptions().listen(emissions.add);
    await pumpEventQueue();
    final second = repository.watchSubscriptions().listen(emissions.add);
    await pumpEventQueue();
    // Open listeners share one copy.
    expect(_sameEpisodes(emissions.first, emissions.last), isTrue);
    final held = emissions.first;

    // One leaves: the other still holds the copy a new listener reuses.
    await first.cancel();
    final third = await repository.watchSubscriptions().first;
    expect(_sameEpisodes(held, third), isTrue);

    // Everyone left: nothing is kept, a new listener reads again.
    await second.cancel();
    final fresh = await repository.watchSubscriptions().first;
    expect(_sameEpisodes(held, fresh), isFalse);
    expect(fresh.map((p) => p.episodes.length), [2, 1]);
  });
}
