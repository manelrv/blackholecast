import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/new_episode.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 11, 24, 12);

Episode _ep(String guid, DateTime? at) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  publishedAt: at,
);

Podcast _pod(List<Episode> episodes) => Podcast(
  feedUrl: Uri.parse('https://example.com/p.xml'),
  title: 'P',
  episodes: episodes,
);

void main() {
  test('newEpisodesSort is the podcast screen order, durations as newest', () {
    EpisodeSort? sort(PodcastType t, EpisodeSort? own, EpisodeSort g) =>
        newEpisodesSort(t, own: own, globalDefault: g);
    const episodic = PodcastType.episodic;
    const serial = PodcastType.serial;
    expect(sort(episodic, null, EpisodeSort.newest), EpisodeSort.newest);
    expect(sort(episodic, null, EpisodeSort.oldest), EpisodeSort.oldest);
    expect(
      sort(episodic, EpisodeSort.oldest, EpisodeSort.newest),
      EpisodeSort.oldest,
    );
    expect(sort(episodic, null, EpisodeSort.longest), EpisodeSort.newest);
    expect(
      sort(episodic, EpisodeSort.shortest, EpisodeSort.oldest),
      EpisodeSort.newest,
    );
    // A serial podcast keeps its listening order unless it chose one.
    expect(sort(serial, null, EpisodeSort.newest), isNull);
    expect(
      sort(serial, EpisodeSort.newest, EpisodeSort.oldest),
      EpisodeSort.newest,
    );
  });
  _newestEpisodeTests();
  _groupTests();
  test('an episode brought back by Load more is never new; an ordinary one '
      'seen just now still is (D43)', () {
    final at = _now.subtract(const Duration(days: 1));
    Episode seen(String guid, DateTime? firstSeen) => Episode(
      guid: guid,
      title: guid,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
      publishedAt: at,
      firstSeenAt: firstSeen,
    );
    final p = _pod([seen('back', loadedBackSeenAt), seen('fresh', _now)]);
    expect(newEpisodes([p], const {}, _now).map((i) => i.episode.guid), [
      'fresh',
    ]);
    expect(newEpisodeCount(p, const {}, _now), 1);
    expect(
      newestEpisodeIsNew(p.episodes[0], const EpisodeState(), _now),
      isFalse,
    );
    expect(
      newestEpisodeIsNew(p.episodes[1], const EpisodeState(), _now),
      isTrue,
    );
  });

  test('a recent untouched newest episode is new', () {
    final p = _pod([_ep('a', _now.subtract(const Duration(days: 1)))]);
    expect(hasNewEpisode(p, const {}, _now), isTrue);
  });

  test('exactly 7 days old is still new; one second more is not', () {
    final edge = _pod([_ep('a', _now.subtract(const Duration(days: 7)))]);
    final past = _pod([
      _ep('a', _now.subtract(const Duration(days: 7, seconds: 1))),
    ]);
    expect(hasNewEpisode(edge, const {}, _now), isTrue);
    expect(hasNewEpisode(past, const {}, _now), isFalse);
  });

  test('played, started or archived newest episode is not new', () {
    final p = _pod([_ep('a', _now.subtract(const Duration(hours: 2)))]);
    for (final state in const [
      EpisodeState(played: true),
      EpisodeState(position: Duration(seconds: 5)),
      EpisodeState(archived: true),
    ]) {
      expect(hasNewEpisode(p, {'a': state}, _now), isFalse, reason: '$state');
    }
  });

  test('only the newest episode counts, wherever it is in the list', () {
    final p = _pod([
      _ep('old', _now.subtract(const Duration(days: 2))),
      _ep('newest', _now.subtract(const Duration(hours: 1))),
    ]);
    expect(
      hasNewEpisode(p, {'newest': const EpisodeState(played: true)}, _now),
      isFalse,
    );
    expect(
      hasNewEpisode(p, {'old': const EpisodeState(played: true)}, _now),
      isTrue,
    );
  });

  test('no episodes, or none with a date, is not new', () {
    expect(hasNewEpisode(_pod(const []), const {}, _now), isFalse);
    expect(hasNewEpisode(_pod([_ep('a', null)]), const {}, _now), isFalse);
  });

  test('remainingParts splits hours and minutes, rounding down', () {
    expect(remainingParts(const Duration(minutes: 116)), (
      hours: 1,
      minutes: 56,
    ));
    expect(remainingParts(const Duration(minutes: 12, seconds: 59)), (
      hours: 0,
      minutes: 12,
    ));
    expect(remainingParts(const Duration(seconds: 59)), (hours: 0, minutes: 0));
    expect(remainingParts(const Duration(hours: 2)), (hours: 2, minutes: 0));
    expect(remainingParts(const Duration(seconds: -5)), (hours: 0, minutes: 0));
  });

  group('newEpisodeCount (the folder card)', () {
    test('counts every untouched episode inside the window', () {
      final p = _pod([
        _ep('a', _now.subtract(const Duration(days: 1))),
        _ep('b', _now.subtract(const Duration(days: 3))),
        _ep('old', _now.subtract(const Duration(days: 8))),
        _ep('undated', null),
      ]);
      expect(newEpisodeCount(p, const {}, _now), 2);
    });

    test('played, started and archived episodes do not count', () {
      final p = _pod([
        _ep('played', _now.subtract(const Duration(hours: 1))),
        _ep('started', _now.subtract(const Duration(hours: 2))),
        _ep('archived', _now.subtract(const Duration(hours: 3))),
        _ep('fresh', _now.subtract(const Duration(hours: 4))),
      ]);
      expect(
        newEpisodeCount(p, {
          'played': const EpisodeState(played: true),
          'started': const EpisodeState(position: Duration(seconds: 5)),
          'archived': const EpisodeState(archived: true),
        }, _now),
        1,
      );
    });

    test('exactly 7 days old counts, one second more does not', () {
      final p = _pod([
        _ep('edge', _now.subtract(const Duration(days: 7))),
        _ep('past', _now.subtract(const Duration(days: 7, seconds: 1))),
      ]);
      expect(newEpisodeCount(p, const {}, _now), 1);
    });
  });
}

void _newestEpisodeTests() {
  group('newestEpisode', () {
    final t = DateTime.utc(2026, 11, 20);

    test('picks the max date; ties keep the first in feed order; null dates '
        'are ignored', () {
      final a = _ep('a', t);
      final b = _ep('b', t.add(const Duration(days: 1)));
      final c = _ep('c', t.add(const Duration(days: 1)));
      final n = _ep('n', null);
      expect(newestEpisode([n, a, b, c]), same(b));
      expect(newestEpisode([c, b, a]), same(c));
      expect(newestEpisode([n]), isNull);
      expect(newestEpisode(const []), isNull);
    });

    test('is the same answer on repeated calls for one list instance', () {
      final list = [_ep('a', t), _ep('b', t.add(const Duration(days: 2)))];
      expect(newestEpisode(list), same(list[1]));
      expect(newestEpisode(list), same(list[1]));
      expect(newestEpisode([_ep('n', null)]), isNull);
    });

    test('is recomputed for a new list instance', () {
      final old = _ep('old', t);
      final fresh = _ep('fresh', t.add(const Duration(days: 3)));
      expect(newestEpisode([old]), same(old));
      expect(newestEpisode([old, fresh]), same(fresh));
    });

    test('hasNewEpisode keeps the scan rule through the memo', () {
      final p = _pod([
        _ep('x', _now.subtract(const Duration(days: 2))),
        _ep('y', _now.subtract(const Duration(days: 2))),
      ]);
      // Tie: the first (x) is the newest, so y's state is irrelevant.
      expect(
        hasNewEpisode(p, {'x': const EpisodeState(played: true)}, _now),
        isFalse,
      );
      expect(
        hasNewEpisode(p, {'y': const EpisodeState(played: true)}, _now),
        isTrue,
      );
      expect(hasNewEpisode(p, const {}, _now), isTrue);
    });
  });
}

void _groupTests() {
  group('groupNewEpisodes', () {
    Podcast show(String name, Map<String, int> hoursAgo) => Podcast(
      feedUrl: Uri.parse('https://example.com/$name.xml'),
      title: name,
      episodes: [
        for (final e in hoursAgo.entries)
          _ep(e.key, _now.subtract(Duration(hours: e.value))),
      ],
    );

    List<NewEpisodeGroup> group(List<Podcast> podcasts) =>
        groupNewEpisodes(newEpisodes(podcasts, const {}, _now));

    test('one group per podcast, in order of its newest episode', () {
      final a = show('a', {'a1': 5, 'a2': 1, 'a3': 9});
      final b = show('b', {'b1': 3});
      final c = show('c', {'c1': 2, 'c2': 4});
      final groups = group([a, b, c]);
      expect(groups.map((g) => g.podcast.title), ['a', 'c', 'b']);
      // Newest first inside a group.
      expect(groups[0].episodes.map((e) => e.guid), ['a2', 'a1', 'a3']);
      expect(groups[1].episodes.map((e) => e.guid), ['c1', 'c2']);
      expect(groups[2].episodes.map((e) => e.guid), ['b1']);
    });

    test('the order follows the latest publication, played ones included, '
        'so a block stays in place while you listen', () {
      final cope = show('cope', {'c1': 1, 'c2': 30, 'c3': 31});
      final others = [
        for (var i = 0; i < 5; i++) show('o$i', {'o$i': 10 + i}),
      ];
      final podcasts = [...others, cope];
      for (final leaving in const [
        EpisodeState(played: true),
        EpisodeState(position: Duration(seconds: 5)),
        EpisodeState(archived: true),
      ]) {
        final states = {EpisodeRef(cope.feedUrl, 'c1'): leaving};
        final groups = groupNewEpisodes(newEpisodes(podcasts, states, _now));
        expect(groups.first.episodes.map((e) => e.guid), ['c2', 'c3']);
        expect(groups.map((g) => g.podcast.title), [
          'cope',
          'o0',
          'o1',
          'o2',
          'o3',
          'o4',
        ]);
      }
    });

    test('groups are by feed, so equal titles stay apart', () {
      final one = show('same', {'x': 1});
      final two = Podcast(
        feedUrl: Uri.parse('https://other.example.com/same.xml'),
        title: 'same',
        episodes: [_ep('y', _now.subtract(const Duration(hours: 2)))],
      );
      expect(group([one, two]), hasLength(2));
    });

    test('nothing new, nothing grouped; leaving episodes shrink a group', () {
      expect(groupNewEpisodes(const []), isEmpty);
      final a = show('a', {'a1': 1, 'a2': 2});
      final states = {
        EpisodeRef(a.feedUrl, 'a1'): const EpisodeState(played: true),
      };
      final groups = groupNewEpisodes(newEpisodes([a], states, _now));
      expect(groups.single.episodes.map((e) => e.guid), ['a2']);
      final none = {
        for (final e in a.episodes)
          EpisodeRef(a.feedUrl, e.guid): const EpisodeState(archived: true),
      };
      expect(groupNewEpisodes(newEpisodes([a], none, _now)), isEmpty);
    });
  });
}
