import 'package:blackholecast/data/transcripts/transcript_export.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

const _segments = [
  TranscriptSegment(
    start: Duration(seconds: 1, milliseconds: 500),
    end: Duration(seconds: 4),
    speaker: 'Ana',
    text: 'Hola  a todos',
  ),
  TranscriptSegment(
    start: Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 4),
    text: 'Una hora\ndespués --> sí',
  ),
  TranscriptSegment(start: Duration(hours: 1, minutes: 3), text: '   '),
  TranscriptSegment(start: Duration(hours: 1, minutes: 4), text: 'Fin'),
];

void main() {
  group('toPlainText', () {
    test('one line per segment, speaker prefix, empty ones left out', () {
      expect(
        toPlainText(_segments),
        'Ana: Hola a todos\nUna hora después --> sí\nFin\n',
      );
    });

    test('a header with the episode and the podcast', () {
      expect(
        toPlainText(
          const [TranscriptSegment(start: Duration.zero, text: 'Hi')],
          episodeTitle: 'Episodio 1',
          podcastTitle: 'Nadie Sabe Nada',
        ),
        'Episodio 1\nNadie Sabe Nada\n\nHi\n',
      );
    });

    test('no segments is an empty text', () {
      expect(toPlainText(const []), '');
    });
  });

  group('toSrt', () {
    test('index, comma timestamps, text, blank line', () {
      expect(
        toSrt(_segments),
        '1\n00:00:01,500 --> 00:00:04,000\nAna: Hola a todos\n\n'
        '2\n01:02:03,004 --> 01:03:00,000\nUna hora después -> sí\n\n'
        '3\n01:04:00,000 --> 01:04:02,000\nFin\n\n',
      );
    });

    test('rounds to the nearest millisecond', () {
      expect(
        toSrt(const [
          TranscriptSegment(
            start: Duration(microseconds: 1000600),
            end: Duration(microseconds: 2000400),
            text: 'x',
          ),
        ]),
        '1\n00:00:01,001 --> 00:00:02,000\nx\n\n',
      );
    });

    test('an end that is not after the start lasts one millisecond', () {
      expect(
        toSrt(const [
          TranscriptSegment(
            start: Duration(seconds: 5),
            end: Duration(seconds: 5),
            text: 'x',
          ),
        ]),
        '1\n00:00:05,000 --> 00:00:05,001\nx\n\n',
      );
    });

    test('no segments is an empty file', () {
      expect(toSrt(const []), '');
    });
  });

  group('toVtt', () {
    test('is the WebVTT the generated store writes', () {
      expect(
        toVtt(_segments),
        'WEBVTT\n\n'
        '00:00:01.500 --> 00:00:04.000\nAna: Hola a todos\n\n'
        '01:02:03.004 --> 01:03:00.000\nUna hora después -> sí\n\n'
        '01:04:00.000 --> 01:04:02.000\nFin\n',
      );
    });
  });

  group('exportFileName', () {
    test('title plus extension', () {
      expect(
        exportFileName('Nadie Sabe Nada - Episodio 123', 'srt'),
        'Nadie Sabe Nada - Episodio 123.srt',
      );
    });

    test('no path separators, control characters or reserved ones', () {
      final name = exportFileName(
        'a/b\\c:d*e?f"g<h>i|j\u0000k\nl\u007fm',
        'txt',
      );
      expect(name, 'a b c d e f g h i j k l m.txt');
    });

    test('collapses spaces; no leading or trailing dots and spaces', () {
      expect(exportFileName('  ..Hola   mundo.. ', 'vtt'), 'Hola mundo.vtt');
    });

    test('empty after cleaning falls back to "transcript"', () {
      expect(exportFileName('///', 'txt'), 'transcript.txt');
      expect(exportFileName('', 'txt'), 'transcript.txt');
    });

    test('at most 80 characters of title (not cutting an emoji in two)', () {
      final name = exportFileName('a' * 200, 'txt');
      expect(name, '${'a' * 80}.txt');
      final emoji = exportFileName('😀' * 100, 'txt');
      expect(emoji, '${'😀' * 80}.txt');
    });
  });
}
