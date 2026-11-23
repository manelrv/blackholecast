import 'package:blackholecast/domain/chapter.dart';
import 'package:flutter_test/flutter_test.dart';

Duration s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  final chapters = [
    Chapter(start: s(0), title: 'Intro'),
    Chapter(start: s(60), title: 'News'),
    Chapter(start: s(300), title: 'Interview'),
  ];

  group('chapterAt', () {
    test('is the last chapter that has started', () {
      expect(chapterAt(chapters, s(0))?.title, 'Intro');
      expect(chapterAt(chapters, s(59))?.title, 'Intro');
      expect(chapterAt(chapters, s(60))?.title, 'News');
      expect(chapterAt(chapters, s(10000))?.title, 'Interview');
    });

    test(
      'a position up to 250 ms before a start already shows that chapter',
      () {
        expect(chapterAt(chapters, s(59.8))?.title, 'News');
        expect(chapterAt(chapters, s(59.75))?.title, 'News');
        expect(chapterAt(chapters, s(59.7))?.title, 'Intro');
        expect(chapterAt(chapters, s(59.6))?.title, 'Intro');
      },
    );

    test('the lookup is stateless: a correction back shows the same', () {
      expect(chapterAt(chapters, s(59.6))?.title, 'Intro');
      expect(chapterAt(chapters, s(60.1))?.title, 'News');
      expect(chapterAt(chapters, s(59.6))?.title, 'Intro');
      expect(chapterAt(chapters, s(59.8))?.title, 'News');
    });

    test('chapters in presentation order are found by time, not by index', () {
      final shuffled = [chapters[2], chapters[0], chapters[1]];
      expect(chapterAt(shuffled, s(100))?.title, 'News');
      expect(chapterIndexAt(shuffled, s(100)), 2);
      expect(previousChapterTarget(shuffled, s(100)), s(60));
      expect(previousChapterTarget(shuffled, s(61)), s(0));
      expect(nextChapterTarget(shuffled, s(100)), s(300));
      expect(nextChapterTarget(shuffled, s(10)), s(60));
    });

    test('is null before the first chapter and without chapters', () {
      final late = [Chapter(start: s(30), title: 'A')];
      expect(chapterAt(late, s(10)), isNull);
      expect(chapterIndexAt(late, s(10)), -1);
      expect(chapterAt(const [], s(10)), isNull);
    });
  });

  group('previousChapterTarget', () {
    test('goes to the start of the current chapter after 3 seconds', () {
      expect(previousChapterTarget(chapters, s(70)), s(60));
      expect(previousChapterTarget(chapters, s(63)), s(60));
    });

    test('goes to the previous chapter within 3 seconds of a start', () {
      expect(previousChapterTarget(chapters, s(62.9)), s(0));
      expect(previousChapterTarget(chapters, s(60)), s(0));
      expect(previousChapterTarget(chapters, s(301)), s(60));
    });

    test('on the first chapter goes to the beginning of the episode', () {
      expect(previousChapterTarget(chapters, s(1)), s(0));
      expect(previousChapterTarget(chapters, s(20)), s(0));
    });

    test('before the first chapter or without chapters goes to zero', () {
      final late = [Chapter(start: s(30), title: 'A')];
      expect(previousChapterTarget(late, s(10)), Duration.zero);
      expect(previousChapterTarget(const [], s(10)), Duration.zero);
    });
  });

  group('nextChapterTarget', () {
    test('is the start of the next chapter', () {
      expect(nextChapterTarget(chapters, s(10)), s(60));
      expect(nextChapterTarget(chapters, s(60)), s(300));
      expect(nextChapterTarget(chapters, s(59.7)), s(60));
      expect(nextChapterTarget(chapters, s(60)), s(300));
      expect(nextChapterTarget(chapters, s(60.1)), s(300));
    });

    test('is null in the last chapter and without chapters', () {
      expect(nextChapterTarget(chapters, s(400)), isNull);
      expect(nextChapterTarget(const [], s(1)), isNull);
    });

    test('before the first chapter it is the first one', () {
      final late = [Chapter(start: s(30), title: 'A')];
      expect(nextChapterTarget(late, s(10)), s(30));
    });
  });

  test('next does not skip an upcoming chapter 250 ms away', () {
    const upcoming = [
      Chapter(start: Duration.zero, title: 'A'),
      Chapter(start: Duration(seconds: 10), title: 'B'),
      Chapter(start: Duration(seconds: 20), title: 'C'),
    ];
    const position = Duration(milliseconds: 9750);
    expect(nextChapterTarget(upcoming, position), const Duration(seconds: 10));
  });

  test('chapters with the same fields are equal', () {
    expect(
      Chapter(start: s(1), title: 'A', url: Uri.parse('https://a.example')),
      Chapter(start: s(1), title: 'A', url: Uri.parse('https://a.example')),
    );
    expect(
      Chapter(start: s(1), title: 'A'),
      isNot(Chapter(start: s(2), title: 'A')),
    );
  });

  test('Previous ignores the display look-ahead inside the 3 s window', () {
    const chapters = [
      Chapter(start: Duration(seconds: 60), title: 'Main'),
      Chapter(start: Duration(seconds: 10), title: 'Opening'),
      Chapter(start: Duration(seconds: 59), title: 'Bridge'),
    ];
    Duration ms(int v) => Duration(milliseconds: v);
    expect(previousChapterTarget(chapters, ms(59749)), ms(10000));
    expect(previousChapterTarget(chapters, ms(59750)), ms(10000));
    expect(previousChapterTarget(chapters, ms(59999)), ms(10000));
    expect(previousChapterTarget(chapters, ms(60000)), ms(59000));
    expect(previousChapterTarget(chapters, ms(62999)), ms(59000));
    expect(previousChapterTarget(chapters, ms(63000)), ms(60000));
  });
}
