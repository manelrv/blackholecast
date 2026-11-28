import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:flutter_test/flutter_test.dart';

/// T1 of `odd/tasks/transcripts.md` (S3, S4): the lines of the transcript
/// index and the snippet shown for a match.
void main() {
  TranscriptSegment seg(int ms, String text, {String? speaker}) =>
      TranscriptSegment(
        start: Duration(milliseconds: ms),
        text: text,
        speaker: speaker,
      );

  Transcript timed(List<TranscriptSegment> s) =>
      Transcript(segments: s, synced: true);

  group('transcriptLines', () {
    test('merges very short cues into one line that starts at the first', () {
      final lines = transcriptLines(
        timed([
          seg(1000, 'Hola'),
          seg(2000, 'a todos'),
          seg(3000, 'y a todas'),
        ]),
      );
      expect(lines.map((l) => (l.start, l.text)), [
        (const Duration(seconds: 1), 'Hola a todos y a todas'),
      ]);
    });

    test('a line is closed once it is long enough', () {
      final long = 'palabra ' * 14; // 112 characters
      final lines = transcriptLines(
        timed([seg(0, long.trim()), seg(4000, 'siguiente')]),
      );
      expect(lines.map((l) => l.start), [
        Duration.zero,
        const Duration(seconds: 4),
      ]);
    });

    test('a finished sentence closes a line that is not tiny', () {
      final lines = transcriptLines(
        timed([
          seg(0, 'Esta es una frase completa y larga.'),
          seg(3000, 'Otra cosa'),
        ]),
      );
      expect(lines.map((l) => l.text), [
        'Esta es una frase completa y larga.',
        'Otra cosa',
      ]);
    });

    test('a tiny sentence does not close a line', () {
      final lines = transcriptLines(
        timed([seg(0, 'Hola.'), seg(1000, 'Qué tal')]),
      );
      expect(lines.map((l) => l.text), ['Hola. Qué tal']);
    });

    test('a long silence or another speaker starts a new line', () {
      final gap = transcriptLines(timed([seg(0, 'uno'), seg(30000, 'dos')]));
      expect(gap.map((l) => l.text), ['uno', 'dos']);
      final speakers = transcriptLines(
        timed([seg(0, 'uno', speaker: 'A'), seg(1000, 'dos', speaker: 'B')]),
      );
      expect(speakers.map((l) => l.text), ['uno', 'dos']);
    });

    test('a static transcript is one line per paragraph without time', () {
      final lines = transcriptLines(
        const Transcript(
          synced: false,
          segments: [
            TranscriptSegment(start: Duration.zero, text: 'Primero'),
            TranscriptSegment(
              start: Duration.zero,
              text: '  Segundo\n  párrafo ',
            ),
          ],
        ),
      );
      expect(lines.map((l) => (l.start, l.text)), [
        (null, 'Primero'),
        (null, 'Segundo párrafo'),
      ]);
    });

    test('blank text is dropped and white space collapsed', () {
      final lines = transcriptLines(
        timed([seg(0, '   '), seg(1000, 'a \n  b')]),
      );
      expect(lines.map((l) => (l.start, l.text)), [
        (const Duration(seconds: 1), 'a b'),
      ]);
    });
  });

  group('transcriptSnippet', () {
    test('a short line is the snippet as it is', () {
      expect(transcriptSnippet('Hola mundo', ['mundo']), 'Hola mundo');
    });

    test('a long line is trimmed around the first match', () {
      final text = '${'relleno ' * 30}la CANCIÓN del verano ${'final ' * 30}';
      final snippet = transcriptSnippet(text, ['cancion']);
      expect(snippet.length, lessThanOrEqualTo(124));
      expect(snippet, contains('CANCIÓN'));
      expect(snippet, startsWith('…'));
      expect(snippet, endsWith('…'));
    });

    test('a match at the start only gets the closing ellipsis', () {
      final text = 'Cancion ${'resto ' * 40}';
      final snippet = transcriptSnippet(text, ['cancion']);
      expect(snippet, startsWith('Cancion'));
      expect(snippet, endsWith('…'));
      expect(snippet.length, lessThanOrEqualTo(122));
    });

    test('without a match it starts at the beginning', () {
      final snippet = transcriptSnippet('abc ' * 60, ['zzz']);
      expect(snippet, startsWith('abc'));
      expect(snippet, endsWith('…'));
    });

    test('a letter SQLite folds but the app does not still finds the match '
        '(ḉ is c with a cedilla and an acute)', () {
      final text = '${'relleno ' * 30}la ḉanción del verano ${'final ' * 30}';
      final snippet = transcriptSnippet(text, ['cancion']);
      expect(snippet, contains('ḉanción'));
      expect(snippet, startsWith('…'));
      expect(snippet.length, lessThanOrEqualTo(124));
      // Another word still decides when it is the one found.
      final both = transcriptSnippet(
        '${'relleno ' * 30}ḉanción y volcán ${'final ' * 30}',
        ['volcan'],
      );
      expect(both, contains('volcán'));
    });

    test('a word whose folding does not change its length is found at the '
        'right place after a letter that folds to several', () {
      // "ß" and "İ" change length when lower-cased: positions must still map.
      final text = '${'İİß ' * 40}la canción del verano ${'final ' * 30}';
      expect(transcriptSnippet(text, ['cancion']), contains('canción'));
    });

    test('a snippet never starts or ends inside a surrogate pair', () {
      bool lone(String s) {
        final u = s.codeUnits;
        for (var i = 0; i < u.length; i++) {
          final high = u[i] >= 0xD800 && u[i] <= 0xDBFF;
          final low = u[i] >= 0xDC00 && u[i] <= 0xDFFF;
          if (high &&
              (i + 1 >= u.length ||
                  !(u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF))) {
            return true;
          }
          if (low && (i == 0 || !(u[i - 1] >= 0xD800 && u[i - 1] <= 0xDBFF))) {
            return true;
          }
        }
        return false;
      }

      for (var before = 30; before <= 70; before++) {
        for (final pad in ['', 'x']) {
          final text = '${'😀' * before}${pad}canción${'😀' * 70}';
          final snippet = transcriptSnippet(text, ['cancion']);
          expect(lone(snippet), isFalse, reason: 'before $before pad "$pad"');
          expect(snippet, contains('canción'));
        }
      }
      // Without a match: the cut at the end.
      for (var n = 55; n <= 65; n++) {
        for (final pad in ['', 'x']) {
          final snippet = transcriptSnippet('$pad${'😀' * (n * 2)}', ['zzz']);
          expect(lone(snippet), isFalse, reason: 'n $n pad "$pad"');
        }
      }
    });
  });
}
