import 'package:blackholecast/domain/continue_listening.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

Episode _episode(String guid) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
);

Podcast _podcast(String host, List<String> guids) => Podcast(
  feedUrl: Uri.parse('https://$host.example.com/feed'),
  title: host,
  episodes: [for (final g in guids) _episode(g)],
);

StartedEpisode _started(Podcast p, String guid, [int seconds = 10]) =>
    StartedEpisode(EpisodeRef(p.feedUrl, guid), Duration(seconds: seconds));

void main() {
  test('keeps the order of the started list and pairs podcast and episode', () {
    final a = _podcast('a', ['a1', 'a2']);
    final b = _podcast('b', ['b1']);
    final items = continueListening(
      [_started(b, 'b1', 5), _started(a, 'a2', 7), _started(a, 'a1', 9)],
      [a, b],
    );
    expect(items.map((i) => i.episode.guid), ['b1', 'a2', 'a1']);
    expect(items.first.podcast.title, 'b');
    expect(items.first.position, const Duration(seconds: 5));
  });

  test(
    'drops episodes of podcasts not subscribed or no longer listing them',
    () {
      final a = _podcast('a', ['a1']);
      final gone = _podcast('gone', ['g1']);
      final items = continueListening(
        [
          _started(gone, 'g1'),
          _started(a, 'dropped-from-feed'),
          _started(a, 'a1'),
        ],
        [a],
      );
      expect(items.map((i) => i.episode.guid), ['a1']);
    },
  );

  test('matches feed URLs after normalization', () {
    final a = _podcast('a', ['a1']);
    final items = continueListening(
      [
        StartedEpisode(
          EpisodeRef(Uri.parse('HTTPS://A.example.com:443/feed'), 'a1'),
          const Duration(seconds: 3),
        ),
      ],
      [a],
    );
    expect(items, hasLength(1));
  });

  test('takes at most ten, after dropping the unlisted ones', () {
    final a = _podcast('a', [for (var i = 0; i < 12; i++) 'e$i']);
    final gone = _podcast('gone', ['g']);
    final started = [
      _started(gone, 'g'),
      for (var i = 0; i < 12; i++) _started(a, 'e$i'),
    ];
    final items = continueListening(started, [a]);
    expect(items, hasLength(10));
    expect(items.first.episode.guid, 'e0');
    expect(items.last.episode.guid, 'e9');
  });

  test('nothing started: empty', () {
    expect(
      continueListening(const [], [
        _podcast('a', ['a1']),
      ]),
      isEmpty,
    );
  });
}
