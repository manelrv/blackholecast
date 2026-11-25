import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/domain/smart_list_automation.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 11, 25, 12);
final _feedA = Uri.parse('https://a.example/feed.xml');
final _feedB = Uri.parse('https://b.example/feed.xml');

SmartListEpisode _ep(String guid, int day, {Uri? feed}) => SmartListEpisode(
  Podcast(feedUrl: feed ?? _feedA, title: 'Show'),
  Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
    publishedAt: DateTime.utc(2026, 11, day),
  ),
);

SmartList _list(
  String id,
  SmartListDefinition definition, {
  String name = 'List',
}) => SmartList(
  id: id,
  name: name,
  colour: SmartListColour.sky,
  definition: definition,
);

const _id1 = '11111111-1111-4111-8111-111111111111';
const _id2 = '22222222-2222-4222-8222-222222222222';

List<String> _guids(Iterable<SmartListEpisode> l) => [
  for (final e in l) e.episode.guid,
];

void main() {
  final episodes = [
    _ep('e1', 20),
    _ep('e2', 21),
    _ep('e3', 22),
    _ep('e4', 23),
    _ep('b1', 24, feed: _feedB),
  ];

  group('smartListAutoDownloadPicks', () {
    test('first keep unplayed, non-archived episodes in list order', () {
      final list = _list(
        _id1,
        const SmartListDefinition(autoDownload: true, keep: 2),
      );
      final picks = smartListAutoDownloadPicks(
        list,
        episodes: episodes,
        states: {
          EpisodeRef(_feedB, 'b1'): const EpisodeState(played: true),
          EpisodeRef(_feedA, 'e3'): const EpisodeState(archived: true),
        },
        archived: {EpisodeRef(_feedA, 'e4')},
        now: _now,
      );
      // newest first: b1 (played), e4 (archived), e3 (archived), e2, e1.
      expect(_guids(picks), ['e2', 'e1']);
    });

    test('a started episode counts as unplayed; a played one never does '
        'even when the list shows played episodes', () {
      final list = _list(
        _id1,
        const SmartListDefinition(
          states: [
            SmartListState.unplayed,
            SmartListState.inProgress,
            SmartListState.played,
          ],
          autoDownload: true,
          keep: 3,
        ),
      );
      final picks = smartListAutoDownloadPicks(
        list,
        episodes: episodes,
        states: {
          EpisodeRef(_feedB, 'b1'): const EpisodeState(played: true),
          EpisodeRef(_feedA, 'e4'): const EpisodeState(
            position: Duration(minutes: 3),
          ),
        },
        now: _now,
      );
      expect(_guids(picks), ['e4', 'e3', 'e2']);
    });

    test('archived episodes of an include_archived list are not picked', () {
      final list = _list(
        _id1,
        const SmartListDefinition(
          includeArchived: true,
          autoDownload: true,
          keep: 1,
        ),
      );
      final picks = smartListAutoDownloadPicks(
        list,
        episodes: episodes,
        archived: {EpisodeRef(_feedB, 'b1')},
        now: _now,
      );
      expect(_guids(picks), ['e4']);
    });

    test('nothing without auto_download, keep, or for a tombstone', () {
      for (final list in [
        _list(_id1, const SmartListDefinition(keep: 2)),
        _list(_id1, const SmartListDefinition(autoDownload: true)),
        _list(
          _id1,
          const SmartListDefinition(autoDownload: true, keep: 2),
        ).copyWith(removed: true),
      ]) {
        expect(
          smartListAutoDownloadPicks(list, episodes: episodes, now: _now),
          isEmpty,
        );
      }
    });

    test('the list limit still caps the candidates', () {
      final list = _list(
        _id1,
        const SmartListDefinition(autoDownload: true, keep: 5, limit: 2),
      );
      expect(
        _guids(smartListAutoDownloadPicks(list, episodes: episodes, now: _now)),
        ['b1', 'e4'],
      );
    });
  });

  group('smartListKeptRefs', () {
    test('the union of the picks of every auto-download list', () {
      final kept = smartListKeptRefs(
        [
          _list(_id1, const SmartListDefinition(autoDownload: true, keep: 1)),
          _list(
            _id2,
            const SmartListDefinition(
              autoDownload: true,
              keep: 1,
              sort: SmartListSort.oldest,
            ),
          ),
          _list(_id1, const SmartListDefinition()),
        ],
        episodes: episodes,
        now: _now,
      );
      expect(kept, {EpisodeRef(_feedB, 'b1'), EpisodeRef(_feedA, 'e1')});
    });
  });

  group('smartListNewCounts', () {
    final newRefs = {
      EpisodeRef(_feedA, 'e4'),
      EpisodeRef(_feedB, 'b1'),
      EpisodeRef(_feedA, 'e1'),
    };

    test('counts the new episodes in each notify list, in list order', () {
      final counts = smartListNewCounts(
        [
          _list(
            _id1,
            const SmartListDefinition(notifyNew: true),
            name: 'Everything',
          ),
          _list(
            _id2,
            SmartListDefinition(podcasts: [_feedB.toString()], notifyNew: true),
            name: 'Only B',
          ),
        ],
        newRefs,
        episodes: episodes,
        now: _now,
      );
      expect(
        [for (final c in counts) (c.name, c.count)],
        [('Everything', 3), ('Only B', 1)],
      );
    });

    test('lists with notify off, or without new matches, are left out', () {
      final counts = smartListNewCounts(
        [
          _list(_id1, const SmartListDefinition()),
          _list(
            _id2,
            const SmartListDefinition(
              notifyNew: true,
              includeWords: ['nothing like this'],
            ),
          ),
        ],
        newRefs,
        episodes: episodes,
        now: _now,
      );
      expect(counts, isEmpty);
    });

    test('a played or archived new episode does not count', () {
      final counts = smartListNewCounts(
        [_list(_id1, const SmartListDefinition(notifyNew: true))],
        newRefs,
        episodes: episodes,
        states: {EpisodeRef(_feedA, 'e4'): const EpisodeState(played: true)},
        archived: {EpisodeRef(_feedB, 'b1')},
        now: _now,
      );
      expect(counts.single.count, 1);
    });
  });
}
