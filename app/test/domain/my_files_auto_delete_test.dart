import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rules of the automatic deletion of My files (I42, S9). A file is the
/// user's only copy, so every boundary is pinned here.
void main() {
  final now = DateTime.utc(2026, 12, 19, 12);
  const day = Duration(days: 1);

  LocalFile file(String id, {required DateTime addedAt}) => LocalFile(
    id: id,
    title: id,
    path: '/files/$id.mp3',
    originalName: '$id.mp3',
    sizeBytes: 10,
    mimeType: 'audio/mpeg',
    addedAt: addedAt,
  );

  EpisodeState played(DateTime at) => EpisodeState(played: true, playedAt: at);

  AutoDeleteReview review(
    List<LocalFile> files, {
    Map<String, EpisodeState> states = const {},
    AutoDeleteSettings settings = const AutoDeleteSettings(),
    AutoDeleteMarks marks = const AutoDeleteMarks(),
    DateTime? at,
    String? loadedId,
  }) => reviewAutoDelete(
    files: files,
    states: states,
    settings: settings,
    marks: marks,
    now: at ?? now,
    loadedId: loadedId,
  );

  group('the defaults', () {
    test('both settings are Never and nothing is on', () {
      const s = AutoDeleteSettings();
      expect(s.played, PlayedFilesRule.never);
      expect(s.unplayed, UnplayedFilesRule.never);
      expect(s.isOn, isFalse);
    });

    test('with both Never nothing is deleted, listed, marked or dropped', () {
      final old = file('old', addedAt: now.subtract(day * 400));
      final done = file('done', addedAt: now.subtract(day * 400));
      final r = review(
        [old, done],
        states: {'done': played(now.subtract(day * 300))},
      );
      expect(r.delete, isEmpty);
      expect(r.soon, isEmpty);
      expect(r.newWarned, isEmpty);
      expect(r.dropWarned, isEmpty);
    });

    test('the rule values', () {
      expect(PlayedFilesRule.whenFinished.delay, Duration.zero);
      expect(PlayedFilesRule.afterOneDay.delay, day);
      expect(PlayedFilesRule.afterSevenDays.delay, day * 7);
      expect(PlayedFilesRule.afterThirtyDays.delay, day * 30);
      expect(PlayedFilesRule.never.delay, isNull);
      expect(UnplayedFilesRule.afterThirtyDays.age, day * 30);
      expect(UnplayedFilesRule.afterSixtyDays.age, day * 60);
      expect(UnplayedFilesRule.afterNinetyDays.age, day * 90);
      expect(UnplayedFilesRule.never.age, isNull);
      expect(autoDeleteWarning, day * 7);
    });
  });

  group('played files', () {
    final f = file('f', addedAt: now.subtract(day * 100));

    test('when finished: a played file goes, an unplayed one stays', () {
      const s = AutoDeleteSettings(played: PlayedFilesRule.whenFinished);
      expect(review([f], states: {'f': played(now)}, settings: s).delete, [
        'f',
      ]);
      expect(review([f], settings: s).delete, isEmpty);
    });

    test('1 day: exactly 24 h after finishing goes, one millisecond less '
        'does not', () {
      const s = AutoDeleteSettings(played: PlayedFilesRule.afterOneDay);
      final at = now.subtract(day);
      expect(review([f], states: {'f': played(at)}, settings: s).delete, ['f']);
      expect(
        review(
          [f],
          states: {'f': played(at.add(const Duration(milliseconds: 1)))},
          settings: s,
        ).delete,
        isEmpty,
      );
    });

    test('7 and 30 days: the boundary is inclusive', () {
      for (final (rule, days) in [
        (PlayedFilesRule.afterSevenDays, 7),
        (PlayedFilesRule.afterThirtyDays, 30),
      ]) {
        final s = AutoDeleteSettings(played: rule);
        final exactly = now.subtract(day * days);
        expect(
          review([f], states: {'f': played(exactly)}, settings: s).delete,
          ['f'],
          reason: '$days days exactly',
        );
        expect(
          review(
            [f],
            states: {'f': played(exactly.add(const Duration(seconds: 1)))},
            settings: s,
          ).delete,
          isEmpty,
          reason: '$days days minus a second',
        );
      }
    });

    test('a day is 24 hours of the instant: the time zone of the clock and '
        'of the stored time change nothing', () {
      const s = AutoDeleteSettings(played: PlayedFilesRule.afterSevenDays);
      // The same instant written with a UTC and with a local DateTime.
      final finished = DateTime.utc(2026, 12, 12, 23, 30);
      final local = DateTime.fromMillisecondsSinceEpoch(
        finished.add(day * 7).millisecondsSinceEpoch,
      );
      expect(
        review(
          [f],
          states: {'f': played(finished)},
          settings: s,
          at: local,
        ).delete,
        ['f'],
      );
      // 23:59 of the seventh calendar day is still before the 7 x 24 h.
      expect(
        review(
          [f],
          states: {'f': played(finished)},
          settings: s,
          at: DateTime.utc(2026, 12, 19, 23, 29),
        ).delete,
        isEmpty,
      );
    });

    test('a finished file marked unplayed again is not deleted by the '
        'finished rule', () {
      const s = AutoDeleteSettings(played: PlayedFilesRule.whenFinished);
      // markUnplayed clears the flag and the time.
      expect(
        review([f], states: {'f': const EpisodeState()}, settings: s).delete,
        isEmpty,
      );
    });

    test(
      'a delayed rule needs the finishing time; "when finished" does not',
      () {
        const noTime = EpisodeState(played: true);
        expect(
          review(
            [f],
            states: {'f': noTime},
            settings: const AutoDeleteSettings(
              played: PlayedFilesRule.afterThirtyDays,
            ),
          ).delete,
          isEmpty,
        );
        expect(
          review(
            [f],
            states: {'f': noTime},
            settings: const AutoDeleteSettings(
              played: PlayedFilesRule.whenFinished,
            ),
          ).delete,
          ['f'],
        );
      },
    );

    test('a file in progress is never a played file', () {
      const s = AutoDeleteSettings(played: PlayedFilesRule.whenFinished);
      expect(
        review(
          [f],
          states: {'f': const EpisodeState(position: Duration(minutes: 3))},
          settings: s,
        ).delete,
        isEmpty,
      );
    });
  });

  group('unplayed files and the warning window', () {
    const s30 = AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays);

    test('before day 23 a file is not listed', () {
      final f = file(
        'f',
        addedAt: now.subtract(day * 23).add(const Duration(seconds: 1)),
      );
      final r = review([f], settings: s30);
      expect(r.soon, isEmpty);
      expect(r.newWarned, isEmpty);
      expect(r.delete, isEmpty);
    });

    test('from exactly 23 days (7 before the 30) it is listed and marked, '
        'with 7 days left, and not deleted', () {
      final f = file('f', addedAt: now.subtract(day * 23));
      final r = review([f], settings: s30);
      expect(r.soon.map((e) => e.file.id), ['f']);
      expect(r.soon.single.daysLeft, 7);
      expect(r.soon.single.deleteAt, now.add(day * 7));
      expect(r.newWarned, {'f'});
      expect(r.delete, isEmpty);
    });

    test('a listed file goes at exactly 30 days when it was marked 7 days '
        'earlier, not a millisecond before', () {
      final f = file('f', addedAt: now.subtract(day * 30));
      final marks = AutoDeleteMarks(warned: {'f': now.subtract(day * 7)});
      expect(review([f], settings: s30, marks: marks).delete, ['f']);
      final early = file(
        'e',
        addedAt: now.subtract(day * 30).add(const Duration(milliseconds: 1)),
      );
      final earlyMarks = AutoDeleteMarks(warned: {'e': now.subtract(day * 8)});
      final r = review([early], settings: s30, marks: earlyMarks);
      expect(r.delete, isEmpty);
      expect(r.soon.single.daysLeft, 1);
    });

    test('days left count up to the next whole day, at least 1', () {
      final f = file(
        'f',
        addedAt: now.subtract(day * 27).subtract(const Duration(hours: 1)),
      );
      // 3 days minus an hour left on the age, marked long ago.
      final marks = AutoDeleteMarks(warned: {'f': now.subtract(day * 9)});
      expect(review([f], settings: s30, marks: marks).soon.single.daysLeft, 3);
    });

    test('the warning must be observed: an old file when the setting is '
        'turned on is only marked, and goes 7 days after the mark', () {
      final old = file('old', addedAt: now.subtract(day * 200));
      final first = review([old], settings: s30);
      expect(first.delete, isEmpty, reason: 'never on the first sight');
      expect(first.newWarned, {'old'});
      expect(first.soon.single.daysLeft, 7);

      final marks = AutoDeleteMarks(warned: {'old': now});
      expect(
        review(
          [old],
          settings: s30,
          marks: marks,
          at: now.add(day * 7).subtract(const Duration(milliseconds: 1)),
        ).delete,
        isEmpty,
      );
      expect(
        review([old], settings: s30, marks: marks, at: now.add(day * 7)).delete,
        ['old'],
      );
    });

    test('60 and 90 days list 7 days before their age', () {
      for (final (rule, days) in [
        (UnplayedFilesRule.afterSixtyDays, 60),
        (UnplayedFilesRule.afterNinetyDays, 90),
      ]) {
        final settings = AutoDeleteSettings(unplayed: rule);
        final before = file(
          'b',
          addedAt: now
              .subtract(day * (days - 7))
              .add(const Duration(minutes: 1)),
        );
        final on = file('o', addedAt: now.subtract(day * (days - 7)));
        final r = review([before, on], settings: settings);
        expect(r.soon.map((e) => e.file.id), ['o'], reason: '$days');
      }
    });

    test('a file played or started leaves the list and loses its mark', () {
      final f = file('f', addedAt: now.subtract(day * 25));
      final marks = AutoDeleteMarks(warned: {'f': now.subtract(day * 2)});
      for (final state in [
        played(now),
        const EpisodeState(position: Duration(minutes: 1)),
      ]) {
        final r = review(
          [f],
          states: {'f': state},
          settings: s30,
          marks: marks,
        );
        expect(r.soon, isEmpty);
        expect(r.dropWarned, {'f'});
        expect(r.delete, isEmpty);
      }
    });

    test('a finished file marked unplayed again goes back through the whole '
        'warning window', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      // The mark was dropped when it was played; unplayed again it is new.
      final r = review([f], states: {'f': const EpisodeState()}, settings: s30);
      expect(r.delete, isEmpty);
      expect(r.newWarned, {'f'});
    });

    test('turning the setting to Never drops every mark and lists nothing', () {
      final f = file('f', addedAt: now.subtract(day * 40));
      final marks = AutoDeleteMarks(warned: {'f': now.subtract(day * 9)});
      final r = review([f], marks: marks);
      expect(r.soon, isEmpty);
      expect(r.delete, isEmpty);
      expect(r.dropWarned, {'f'});
    });

    test(
      'raising the age takes a file out of the window and drops its mark',
      () {
        final f = file('f', addedAt: now.subtract(day * 40));
        final marks = AutoDeleteMarks(warned: {'f': now.subtract(day * 9)});
        final r = review(
          [f],
          settings: const AutoDeleteSettings(
            unplayed: UnplayedFilesRule.afterNinetyDays,
          ),
          marks: marks,
        );
        expect(r.soon, isEmpty);
        expect(r.delete, isEmpty);
        expect(r.dropWarned, {'f'});
      },
    );

    test('the list is ordered by days left, then by title', () {
      final a = file('a', addedAt: now.subtract(day * 25));
      final b = file('b', addedAt: now.subtract(day * 29));
      final c = file('c', addedAt: now.subtract(day * 25));
      final r = review(
        [a, b, c],
        settings: s30,
        marks: AutoDeleteMarks(
          warned: {
            'a': now.subtract(day * 5),
            'b': now.subtract(day * 5),
            'c': now.subtract(day * 5),
          },
        ),
      );
      expect(r.soon.map((e) => e.file.id), ['b', 'a', 'c']);
    });
  });

  group('Keep', () {
    test('a kept file is neither listed nor deleted, by either rule', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final marks = AutoDeleteMarks(kept: {'f'});
      final unplayed = review(
        [f],
        settings: const AutoDeleteSettings(
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
        marks: marks,
      );
      expect(unplayed.soon, isEmpty);
      expect(unplayed.delete, isEmpty);
      expect(unplayed.newWarned, isEmpty);
      final done = review(
        [f],
        states: {'f': played(now.subtract(day * 90))},
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
        marks: marks,
      );
      expect(done.delete, isEmpty);
    });

    test('keeps and marks of files that no longer exist are dropped', () {
      final r = review(
        const [],
        marks: AutoDeleteMarks(warned: {'gone': now}, kept: {'gone2'}),
      );
      expect(r.dropWarned, {'gone'});
      expect(r.dropKept, {'gone2'});
    });
  });

  group('the file loaded in the player', () {
    test('is never deleted by either rule, and stays listed', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final done = review(
        [f],
        states: {'f': played(now)},
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
        loadedId: 'f',
      );
      expect(done.delete, isEmpty);
      final marks = AutoDeleteMarks(warned: {'f': now.subtract(day * 9)});
      final aged = review(
        [f],
        settings: const AutoDeleteSettings(
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
        marks: marks,
        loadedId: 'f',
      );
      expect(aged.delete, isEmpty);
      expect(aged.soon.map((e) => e.file.id), ['f']);
    });

    test('another file is still deleted', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final r = review(
        [f],
        states: {'f': played(now)},
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
        loadedId: 'other',
      );
      expect(r.delete, ['f']);
    });
  });
  group('fail closed', () {
    test('corrupt marks: nothing deleted, listed or recorded', () {
      final old = file('old', addedAt: now.subtract(day * 400));
      final done = file('done', addedAt: now.subtract(day * 400));
      final r = review(
        [old, done],
        states: {'done': played(now.subtract(day * 300))},
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
        marks: const AutoDeleteMarks.corrupt(),
      );
      expect(r.delete, isEmpty);
      expect(r.soon, isEmpty);
      expect(r.newWarned, isEmpty);
      expect(r.dropWarned, isEmpty);
      expect(r.dropKept, isEmpty);
    });

    const s30 = AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays);

    test('a mark from before the file was added is no mark: it is warned '
        'again and not deleted', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      for (final bad in [
        DateTime.fromMicrosecondsSinceEpoch(0, isUtc: true),
        f.addedAt.subtract(const Duration(microseconds: 1)),
      ]) {
        final r = review(
          [f],
          settings: s30,
          marks: AutoDeleteMarks(warned: {'f': bad}),
        );
        expect(r.delete, isEmpty);
        expect(r.newWarned, {'f'});
        expect(r.soon.single.daysLeft, 7);
        expect(r.soon.single.due, isFalse);
      }
    });

    test('a mark exactly at the added time is valid', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final r = review(
        [f],
        settings: s30,
        marks: AutoDeleteMarks(warned: {'f': now.subtract(day * 8)}),
        at: now,
      );
      expect(r.delete, ['f']);
      final edge = file('e', addedAt: now.subtract(day * 31));
      expect(
        review(
          [edge],
          settings: s30,
          marks: AutoDeleteMarks(warned: {'e': edge.addedAt}),
        ).delete,
        ['e'],
      );
    });

    test('a mark from the future is no mark', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final r = review(
        [f],
        settings: s30,
        marks: AutoDeleteMarks(
          warned: {'f': now.add(const Duration(microseconds: 1))},
        ),
      );
      expect(r.delete, isEmpty);
      expect(r.newWarned, {'f'});
    });

    test('a played file with a saved position is being played again: not '
        'due, by either played rule', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final replay = EpisodeState(
        played: true,
        playedAt: now.subtract(day * 90),
        position: const Duration(minutes: 2),
      );
      for (final rule in [
        PlayedFilesRule.whenFinished,
        PlayedFilesRule.afterOneDay,
        PlayedFilesRule.afterThirtyDays,
      ]) {
        expect(
          review(
            [f],
            states: {'f': replay},
            settings: AutoDeleteSettings(played: rule),
          ).delete,
          isEmpty,
          reason: rule.name,
        );
      }
    });

    test('the second finish of a file puts it back in the played rule', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      const s = AutoDeleteSettings(played: PlayedFilesRule.afterSevenDays);
      // Finished 8 days ago, replayed, finished again a day ago: not due.
      expect(
        review(
          [f],
          states: {'f': played(now.subtract(day))},
          settings: s,
        ).delete,
        isEmpty,
      );
    });

    test('a due file that is loaded says it is due, and is not deleted', () {
      final f = file('f', addedAt: now.subtract(day * 100));
      final r = review(
        [f],
        settings: s30,
        marks: AutoDeleteMarks(warned: {'f': now.subtract(day * 9)}),
        loadedId: 'f',
      );
      expect(r.delete, isEmpty);
      expect(r.soon.single.due, isTrue);
    });
  });
}
