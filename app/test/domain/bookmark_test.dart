import 'package:blackholecast/domain/bookmark.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_bookmark_repository.dart';
import '../support/fake_episode_player.dart';
import '../support/pump_app.dart' show podcastOf;

import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';

void main() {
  final podcast = podcastOf(
    'Alpha',
    episodes: [
      Episode(
        guid: 'ep-1',
        title: 'One',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/1.mp3')),
      ),
    ],
  );

  test(
    'bookmarkNow saves the loaded episode at its position, no note',
    () async {
      final player = FakeEpisodePlayer()
        ..emit(
          PlaybackState(
            podcast: podcast,
            episode: podcast.episodes.first,
            position: const Duration(
              minutes: 12,
              seconds: 34,
              microseconds: 999,
            ),
          ),
        );
      final repository = FakeBookmarkRepository();
      final b = await bookmarkNow(player, repository);
      expect(b, isNotNull);
      expect(b!.feedUrl, podcast.feedUrl);
      expect(b.guid, 'ep-1');
      expect(b.position, const Duration(minutes: 12, seconds: 34));
      expect(b.note, '');
      expect(repository.current, [b]);
    },
  );

  test('bookmarkNow with nothing loaded saves nothing', () async {
    final repository = FakeBookmarkRepository();
    expect(await bookmarkNow(FakeEpisodePlayer(), repository), isNull);
    expect(repository.writes, isEmpty);
  });

  test('note rules: 1000 runes, LF CR tab only', () {
    expect(isValidBookmarkNote(''), isTrue);
    expect(isValidBookmarkNote('😀' * 1000), isTrue);
    expect(isValidBookmarkNote('😀' * 1001), isFalse);
    expect(isValidBookmarkNote('a\nb\rc\td'), isTrue);
    expect(isValidBookmarkNote('a\u0000'), isFalse);
    expect(isValidBookmarkNote('a\u0085'), isFalse);
  });

  group('bookmarkIssues feed URL mirrors the server validFeedURL', () {
    Set<BookmarkIssue> issues(String url) => bookmarkIssues(
      id: 'abcdef00-1234-5678-90ab-000000000001',
      feedUrl: url,
      guid: 'e',
      positionMs: 0,
      note: '',
    );

    test('accepted', () {
      for (final url in [
        'https://%C3%A9.example/rss',
        'https://example.test/a\u00a0b',
        'HTTPS://OTHER.EXAMPLE:443/rss',
      ]) {
        expect(issues(url), isEmpty, reason: url);
      }
    });

    test('refused', () {
      for (final url in [
        'https://@example.test/rss',
        'https://example.test:bad/rss',
        'https://example.test/rss%xx',
        'https://example.test/a b',
        'https://a%2Fb.test/rss',
      ]) {
        expect(issues(url), {BookmarkIssue.feedUrl}, reason: url);
      }
    });
  });
}
