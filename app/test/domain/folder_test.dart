import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
  Folder folder({String id = id, String name = 'News', int position = 0}) =>
      Folder(
        id: id,
        name: name,
        colour: SmartListColour.sky,
        icon: FolderIcon.news,
        position: position,
      );

  test('a valid folder has no issues', () {
    expect(folder().issues, isEmpty);
    expect(folder(name: 'x' * 40).issues, isEmpty);
    expect(folder(name: '🎧' * 40).issues, isEmpty);
    expect(folder(position: maxFolderPosition).issues, isEmpty);
  });

  test('a whitespace-only name is as valid as the server says', () {
    expect(folder(name: '   ').issues, isEmpty);
    expect(folder(name: '\u00a0').issues, isEmpty);
  });

  test('the membership feed rule is the plain one: a raw NBSP is fine', () {
    expect(
      isSyncableMembershipUrl('https://example.test/premium\u00a0feed'),
      isTrue,
    );
    expect(isSyncableMembershipUrl('https://example.test/a feed'), isFalse);
  });

  test('the server rules for a folder are mirrored', () {
    expect(folder(id: 'A' * 36).issues, {FolderIssue.id});
    expect(folder(id: '').issues, {FolderIssue.id});
    expect(folder(name: '').issues, {FolderIssue.name});
    expect(folder(name: 'x' * 41).issues, {FolderIssue.name});
    expect(folder(name: 'a\nb').issues, {FolderIssue.name});
    expect(folder(position: -1).issues, {FolderIssue.position});
    expect(folder(position: maxFolderPosition + 1).issues, {
      FolderIssue.position,
    });
  });

  test('icon tokens are the wire values and unknown ones are null', () {
    expect(
      [for (final i in FolderIcon.values) i.name],
      [
        'folder',
        'star',
        'heart',
        'news',
        'tech',
        'sports',
        'music',
        'kids',
        'learn',
        'comedy',
      ],
    );
    expect(FolderIcon.fromToken('tech'), FolderIcon.tech);
    expect(FolderIcon.fromToken('nope'), isNull);
    expect(FolderIcon.fromToken(null), isNull);
  });

  test('the colours are the smart list palette', () {
    expect(SmartListColour.values.length, 6);
  });

  test('new ids are canonical lower-case UUIDs', () {
    expect(newFolderId(), matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(isCanonicalUuid(newFolderId()), isTrue);
    expect(isCanonicalUuid(id.toUpperCase()), isFalse);
  });

  group('folderPlayNewPicks', () {
    final day = DateTime.utc(2026, 11, 20);
    Episode ep(String guid, int? daysAfter) => Episode(
      guid: guid,
      title: guid,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
      publishedAt: daysAfter == null
          ? null
          : day.add(Duration(days: daysAfter)),
    );
    final feedA = Uri.parse('https://a.example/feed');
    final feedB = Uri.parse('https://b.example/feed');
    final a = Podcast(
      feedUrl: feedA,
      title: 'A',
      episodes: [ep('a-old', 0), ep('a-new', 2), ep('a-mid', 1)],
    );
    final b = Podcast(feedUrl: feedB, title: 'B', episodes: [ep('b1', 1)]);

    List<String> guids(
      Iterable<Podcast> podcasts, {
      Map<EpisodeRef, EpisodeState> states = const {},
      Set<EpisodeRef> queued = const {},
      DateTime? now,
    }) => [
      for (final p in folderPlayNewPicks(
        podcasts,
        states: states,
        queued: queued,
        now: now ?? day.add(const Duration(days: 3)),
      ))
        p.episode.guid,
    ];

    test('podcasts in the given order, newest first within each', () {
      expect(guids([a, b]), ['a-new', 'a-mid', 'a-old', 'b1']);
      expect(guids([b, a]), ['b1', 'a-new', 'a-mid', 'a-old']);
    });

    test('played, started and archived episodes are left out', () {
      expect(
        guids(
          [a],
          states: {
            EpisodeRef(feedA, 'a-new'): const EpisodeState(played: true),
            EpisodeRef(feedA, 'a-mid'): const EpisodeState(
              position: Duration(seconds: 3),
            ),
            EpisodeRef(feedA, 'a-old'): const EpisodeState(archived: true),
          },
        ),
        isEmpty,
      );
    });

    test('episodes already queued are skipped', () {
      expect(
        guids(
          [a, b],
          queued: {EpisodeRef(feedA, 'a-mid'), EpisodeRef(feedB, 'b1')},
        ),
        ['a-new', 'a-old'],
      );
    });

    test('undated episodes and ones older than 7 days are left out', () {
      final c = Podcast(
        feedUrl: feedA,
        title: 'C',
        episodes: [ep('u1', null), ep('d', 1), ep('old', -1), ep('edge', 0)],
      );
      // 'edge' is exactly 7 days old at day + 7 (counts); 'old' is 8 (no).
      expect(guids([c], now: day.add(const Duration(days: 7))), ['d', 'edge']);
      expect(guids([c], now: day.add(const Duration(days: 8))), ['d']);
    });

    test('an empty folder has nothing to play', () {
      expect(guids(const []), isEmpty);
    });
  });
}
