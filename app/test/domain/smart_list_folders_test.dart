import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/domain/smart_list_automation.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 11, 25, 12);
final _feedA = Uri.parse('https://a.example/feed.xml');
final _feedB = Uri.parse('https://b.example/feed.xml');
final _feedC = Uri.parse('https://c.example/feed.xml');
const _f1 = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
const _f2 = '3f2504e0-4f89-41d3-9a0c-0305e82c3302';
const _f3 = '3f2504e0-4f89-41d3-9a0c-0305e82c3303';

SmartListEpisode _ep(String guid, Uri feed) => SmartListEpisode(
  Podcast(feedUrl: feed, title: 'Show'),
  Episode(
    guid: guid,
    title: 'Episode',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
  ),
);

final _episodes = [_ep('a', _feedA), _ep('b', _feedB), _ep('c', _feedC)];

List<String> _eval(
  SmartListDefinition d, {
  Map<String, String> folderOf = const {},
}) => [
  for (final e in evaluateSmartList(
    d,
    episodes: _episodes,
    folderOf: folderOf,
    now: _now,
  ))
    e.episode.guid,
];

void main() {
  final inFolders = {_feedA.toString(): _f1, _feedB.toString(): _f2};

  group('the folders field', () {
    test('absent means no folder filter and is not in the wire shape', () {
      const d = SmartListDefinition();
      expect(d.folders, isEmpty);
      expect(d.toJson().containsKey('folders'), isFalse);
      expect(d.toJson(), hasLength(14));
      expect(d.issues, isEmpty);
    });

    test('1 to 50 distinct canonical UUIDs are valid and sent', () {
      const d = SmartListDefinition(folders: [_f1, _f2]);
      expect(d.issues, isEmpty);
      expect(d.toJson()['folders'], [_f1, _f2]);
      final fifty = [
        for (var i = 0; i < 50; i++)
          '3f2504e0-4f89-41d3-9a0c-${i.toRadixString(16).padLeft(12, '0')}',
      ];
      expect(SmartListDefinition(folders: fifty).issues, isEmpty);
    });

    test('51, a repeat, or a bad id are refused as given', () {
      final fiftyOne = [
        for (var i = 0; i < 51; i++)
          '3f2504e0-4f89-41d3-9a0c-${i.toRadixString(16).padLeft(12, '0')}',
      ];
      expect(SmartListDefinition(folders: fiftyOne).issues, {
        SmartListIssue.folders,
      });
      expect(const SmartListDefinition(folders: [_f1, _f1]).issues, {
        SmartListIssue.folders,
      });
      expect(SmartListDefinition(folders: [_f1.toUpperCase()]).issues, {
        SmartListIssue.folders,
      });
      expect(const SmartListDefinition(folders: ['x']).issues, {
        SmartListIssue.folders,
      });
    });

    test(
      'fromJson reads it back; absent is none; null or a non-list fails',
      () {
        const d = SmartListDefinition(folders: [_f1]);
        expect(SmartListDefinition.fromJson(d.toJson()), d);
        final plain = const SmartListDefinition().toJson();
        expect(SmartListDefinition.fromJson(plain)!.folders, isEmpty);
        expect(
          SmartListDefinition.fromJson({...plain, 'folders': null}),
          isNull,
        );
        expect(
          SmartListDefinition.fromJson({...plain, 'folders': 'x'}),
          isNull,
        );
        expect(
          SmartListDefinition.fromJson({
            ...plain,
            'folders': [1],
          }),
          isNull,
        );
      },
    );

    test('equality and copyWith include folders', () {
      const a = SmartListDefinition(folders: [_f1]);
      expect(a, const SmartListDefinition(folders: [_f1]));
      expect(a == const SmartListDefinition(), isFalse);
      expect(
        a.copyWith(folders: const []).toJson().containsKey('folders'),
        isFalse,
      );
      expect(a.hashCode, const SmartListDefinition(folders: [_f1]).hashCode);
    });
  });

  group('evaluation with folders', () {
    test('no folders: unchanged (all, or the podcasts filter)', () {
      expect(_eval(const SmartListDefinition(), folderOf: inFolders), [
        'a',
        'b',
        'c',
      ]);
      expect(
        _eval(
          SmartListDefinition(podcasts: [_feedC.toString()]),
          folderOf: inFolders,
        ),
        ['c'],
      );
    });

    test('folders alone take the podcasts in those folders only', () {
      expect(
        _eval(const SmartListDefinition(folders: [_f1]), folderOf: inFolders),
        ['a'],
      );
      expect(
        _eval(
          const SmartListDefinition(folders: [_f1, _f2]),
          folderOf: inFolders,
        ),
        ['a', 'b'],
      );
    });

    test('folders and podcasts together are a union', () {
      expect(
        _eval(
          SmartListDefinition(
            podcasts: [_feedC.toString()],
            folders: const [_f1],
          ),
          folderOf: inFolders,
        ),
        ['a', 'c'],
      );
      // A podcast in the list and in a chosen folder is not repeated.
      expect(
        _eval(
          SmartListDefinition(
            podcasts: [_feedA.toString()],
            folders: const [_f1],
          ),
          folderOf: inFolders,
        ),
        ['a'],
      );
    });

    test('unknown folder ids are ignored; a loose podcast never matches', () {
      expect(
        _eval(const SmartListDefinition(folders: [_f3]), folderOf: inFolders),
        isEmpty,
      );
      expect(
        _eval(
          const SmartListDefinition(folders: [_f3, _f2]),
          folderOf: inFolders,
        ),
        ['b'],
      );
      expect(_eval(const SmartListDefinition(folders: [_f1])), isEmpty);
    });

    test('the other filters still apply to the folder podcasts', () {
      expect(
        [
          for (final e in evaluateSmartList(
            const SmartListDefinition(folders: [_f1, _f2]),
            episodes: _episodes,
            folderOf: inFolders,
            states: {EpisodeRef(_feedA, 'a'): const EpisodeState(played: true)},
            now: _now,
          ))
            e.episode.guid,
        ],
        ['b'],
      );
    });
  });

  test('the automation sees folders too', () {
    final list = SmartList(
      id: _f1,
      name: 'F',
      colour: SmartListColour.sky,
      definition: const SmartListDefinition(
        folders: [_f1],
        autoDownload: true,
        keep: 5,
        notifyNew: true,
      ),
    );
    List<String> guids(Iterable<SmartListEpisode> l) => [
      for (final e in l) e.episode.guid,
    ];
    expect(
      guids(
        smartListAutoDownloadPicks(
          list,
          episodes: _episodes,
          folderOf: inFolders,
          now: _now,
        ),
      ),
      ['a'],
    );
    expect(
      smartListKeptRefs(
        [list],
        episodes: _episodes,
        folderOf: inFolders,
        now: _now,
      ),
      {EpisodeRef(_feedA, 'a')},
    );
    expect(
      smartListNewCounts(
        [list],
        {EpisodeRef(_feedA, 'a'), EpisodeRef(_feedB, 'b')},
        episodes: _episodes,
        folderOf: inFolders,
        now: _now,
      ),
      [const SmartListNewCount('F', 1)],
    );
  });
}
