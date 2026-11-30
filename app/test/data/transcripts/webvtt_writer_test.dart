import 'dart:convert';

import 'package:blackholecast/data/transcripts/transcript_parsers.dart';
import 'package:blackholecast/data/transcripts/webvtt_writer.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

/// T4 (S4): the WebVTT file of a transcript generated on the device.
TranscriptSegment _seg(int startMs, String text, {int? endMs}) =>
    TranscriptSegment(
      start: Duration(milliseconds: startMs),
      end: endMs == null ? null : Duration(milliseconds: endMs),
      text: text,
    );

Transcript _roundTrip(List<TranscriptSegment> segments) =>
    parseTranscript(utf8.encode(encodeWebVtt(segments)), TranscriptFormat.vtt);

void main() {
  test(
    'writes a WEBVTT header and one cue per segment with hour timestamps',
    () {
      expect(
        encodeWebVtt([
          _seg(1500, 'Hola', endMs: 3250),
          _seg(3723004, 'Adeu', endMs: 3725000),
        ]),
        'WEBVTT\n\n'
        '00:00:01.500 --> 00:00:03.250\nHola\n\n'
        '01:02:03.004 --> 01:02:05.000\nAdeu\n',
      );
    },
  );

  test('a segment without an end lasts until the next one starts, the last '
      'one a few seconds', () {
    final out = encodeWebVtt([_seg(1000, 'a'), _seg(4000, 'b')]);
    expect(out, contains('00:00:01.000 --> 00:00:04.000\na'));
    expect(out, contains('00:00:04.000 --> 00:00:06.000\nb'));
  });

  test('an end that is not after the start is fixed so the cue is valid', () {
    final out = encodeWebVtt([_seg(5000, 'a', endMs: 5000)]);
    expect(out, contains('00:00:05.000 --> 00:00:05.001\na'));
  });

  test('text is cleaned: white space collapsed, no blank line, no arrow', () {
    final out = encodeWebVtt([
      _seg(0, '  uno\n\n  dos   -->  tres  ', endMs: 1000),
    ]);
    expect(out, contains('\nuno dos -> tres\n'));
    expect('-->'.allMatches(out).length, 1);
  });

  test('segments with no text are left out', () {
    final out = encodeWebVtt([_seg(0, '  ', endMs: 1000), _seg(1000, 'x')]);
    expect('-->'.allMatches(out).length, 1);
  });

  test('no segments is just the header', () {
    expect(encodeWebVtt(const []), 'WEBVTT\n');
  });

  test('the file reads back with the app parser: times, text and order', () {
    final back = _roundTrip([
      _seg(0, 'Primera línea', endMs: 2000),
      _seg(2000, 'Segona línia, amb accents: àèü', endMs: 4500),
      _seg(3600000, 'Una hora después', endMs: 3602000),
    ]);
    expect(back.synced, isTrue);
    expect(
      [for (final s in back.segments) s.start.inMilliseconds],
      [0, 2000, 3600000],
    );
    expect(
      [for (final s in back.segments) s.text],
      ['Primera línea', 'Segona línia, amb accents: àèü', 'Una hora después'],
    );
    expect(back.segments[1].end, const Duration(milliseconds: 4500));
  });
}
