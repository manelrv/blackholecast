import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/local_file_samples.dart';

List<String> ids(Iterable<dynamic> files) => [for (final f in files) f.id];

void main() {
  final a = localFileOf(
    'a',
    title: 'Zeta',
    album: 'Beta',
    artist: 'Ana',
    duration: const Duration(minutes: 5),
    minute: 1,
  );
  final b = localFileOf(
    'b',
    title: 'alpha',
    album: 'beta',
    duration: const Duration(minutes: 30),
    minute: 2,
  );
  final c = localFileOf('c', title: 'Mid', album: '  ', minute: 3);
  final d = localFileOf(
    'd',
    title: 'Dee',
    album: 'Alfa',
    artist: 'ana',
    duration: const Duration(minutes: 5),
    minute: 4,
  );
  final all = [a, b, c, d];
  final states = {
    'a': const EpisodeState(position: Duration(minutes: 1)),
    'b': const EpisodeState(played: true),
    'c': const EpisodeState(position: Duration(minutes: 2)),
  };

  group('localFileStatus', () {
    test('played wins over a position; a position is in progress', () {
      expect(localFileStatus(null), LocalFileStatus.unplayed);
      expect(localFileStatus(const EpisodeState()), LocalFileStatus.unplayed);
      expect(
        localFileStatus(const EpisodeState(position: Duration(seconds: 3))),
        LocalFileStatus.inProgress,
      );
      expect(
        localFileStatus(
          const EpisodeState(played: true, position: Duration(seconds: 3)),
        ),
        LocalFileStatus.played,
      );
    });
  });

  group('sortLocalFiles', () {
    test('recent: newest import first', () {
      expect(ids(sortLocalFiles(all, {}, LocalFileSort.recent)), [
        'd',
        'c',
        'b',
        'a',
      ]);
    });

    test('title: A to Z ignoring case; a rename counts', () {
      final renamed = localFileOf('e', title: 'Aaa', renamedTitle: 'Zzz');
      expect(ids(sortLocalFiles([...all, renamed], {}, LocalFileSort.title)), [
        'b',
        'd',
        'c',
        'a',
        'e',
      ]);
    });

    test('duration: longest first, unknown last, ties newest first', () {
      expect(ids(sortLocalFiles(all, {}, LocalFileSort.duration)), [
        'b',
        'd',
        'a',
        'c',
      ]);
    });

    test('in progress first, then the rest newest first', () {
      expect(ids(sortLocalFiles(all, states, LocalFileSort.inProgress)), [
        'c',
        'a',
        'd',
        'b',
      ]);
    });
  });

  group('groupLocalFiles', () {
    test('album: A to Z ignoring case, untagged last, sorted inside', () {
      final groups = groupLocalFiles(
        all,
        {},
        LocalFileGroupBy.album,
        LocalFileSort.title,
      );
      expect([for (final g in groups) g.key], ['Alfa', 'Beta', 'beta', '']);
      expect(groups.last.name, isNull);
      expect(ids(groups.last.files), ['c']);
    });

    test('artist: untagged files go to the last group', () {
      final groups = groupLocalFiles(
        all,
        {},
        LocalFileGroupBy.artist,
        LocalFileSort.recent,
      );
      expect([for (final g in groups) g.key], ['Ana', 'ana', '']);
      expect(ids(groups.last.files), ['c', 'b']);
    });

    test('status: in progress, unplayed, played; empty groups left out', () {
      final groups = groupLocalFiles(
        all,
        states,
        LocalFileGroupBy.status,
        LocalFileSort.recent,
      );
      expect(
        [for (final g in groups) g.status],
        [
          LocalFileStatus.inProgress,
          LocalFileStatus.unplayed,
          LocalFileStatus.played,
        ],
      );
      expect(ids(groups.first.files), ['c', 'a']);
      final onlyUnplayed = groupLocalFiles(
        [d],
        {},
        LocalFileGroupBy.status,
        LocalFileSort.recent,
      );
      expect([for (final g in onlyUnplayed) g.key], ['unplayed']);
    });

    test('the sort applies inside each group', () {
      final groups = groupLocalFiles(
        [
          b,
          localFileOf('x', album: 'beta', minute: 9, duration: Duration.zero),
        ],
        {},
        LocalFileGroupBy.album,
        LocalFileSort.duration,
      );
      expect(ids(groups.single.files), ['b', 'x']);
    });
  });

  test('a group is collapsed unless it is stored as open', () {
    const view = MyFilesView(
      expanded: {
        LocalFileGroupBy.album: {'Beta'},
      },
    );
    expect(view.isExpanded(LocalFileGroupBy.album, 'Beta'), isTrue);
    expect(view.isExpanded(LocalFileGroupBy.album, 'Alfa'), isFalse);
    expect(view.isExpanded(LocalFileGroupBy.artist, 'Beta'), isFalse);
  });
}
