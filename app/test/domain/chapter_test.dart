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

    test('tolerates a seek that lands a little before the start', () {
      expect(chapterAt(chapters, s(59.7))?.title, 'News');
      expect(chapterAt(chapters, s(59.4))?.title, 'Intro');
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
      expect(nextChapterTarget(chapters, s(59.7)), s(300));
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
}
