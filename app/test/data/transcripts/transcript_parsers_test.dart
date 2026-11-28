import 'dart:convert';

import 'package:blackholecast/data/transcripts/transcript_parsers.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

Duration ms(int v) => Duration(milliseconds: v);

List<(int, int?, String?, String)> flat(List<TranscriptSegment> segments) => [
  for (final s in segments)
    (s.start.inMilliseconds, s.end?.inMilliseconds, s.speaker, s.text),
];

/// [text] as UTF-16 code units in the given byte order, with an optional BOM.
List<int> utf16(String text, {required bool little, bool bom = true}) => [
  if (bom) ...(little ? [0xFF, 0xFE] : [0xFE, 0xFF]),
  for (final unit in text.codeUnits)
    ...(little ? [unit & 0xFF, unit >> 8] : [unit >> 8, unit & 0xFF]),
];

void main() {
  group('decoding', () {
    const vtt =
        'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHola, canción 😀 — ¿qué tal?\n';

    test('UTF-16 little endian with a BOM', () {
      final t = parseTranscript(utf16(vtt, little: true), TranscriptFormat.vtt);
      expect(flat(t.segments), [
        (1000, 2000, null, 'Hola, canción 😀 — ¿qué tal?'),
      ]);
    });

    test('UTF-16 big endian with a BOM', () {
      final t = parseTranscript(
        utf16(vtt, little: false),
        TranscriptFormat.vtt,
      );
      expect(flat(t.segments), [
        (1000, 2000, null, 'Hola, canción 😀 — ¿qué tal?'),
      ]);
    });

    test('UTF-8 with a BOM', () {
      final t = parseTranscript([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(vtt),
      ], TranscriptFormat.vtt);
      expect(flat(t.segments).single.$4, 'Hola, canción 😀 — ¿qué tal?');
    });

    test('decodeTranscriptText: BOMs dropped, UTF-16 for every format', () {
      expect(decodeTranscriptText(utf16('añ', little: true)), 'añ');
      expect(decodeTranscriptText(utf16('añ', little: false)), 'añ');
      expect(decodeTranscriptText([0xEF, 0xBB, 0xBF, 0x61]), 'a');
      final html = parseTranscript(
        utf16('<p>Hola</p>', little: true),
        TranscriptFormat.html,
      );
      expect(html.segments.single.text, 'Hola');
      final json = parseTranscript(
        utf16('{"segments":[{"startTime":1,"body":"Sí"}]}', little: false),
        TranscriptFormat.json,
      );
      expect(json.segments.single.text, 'Sí');
    });

    test('an odd trailing byte and a lone surrogate never throw', () {
      final bytes = [...utf16('ab', little: true), 0x41];
      expect(decodeTranscriptText(bytes), 'ab');
      final lone = [0xFF, 0xFE, 0x00, 0xD8, 0x61, 0x00];
      expect(decodeTranscriptText(lone), '\uFFFDa');
      expect(decodeTranscriptText([0xFF, 0xFE]), '');
    });

    test('without a BOM the bytes are UTF-8 as before', () {
      expect(decodeTranscriptText(utf8.encode('añ')), 'añ');
      expect(decodeTranscriptText(const []), '');
    });
  });

  group('WebVTT', () {
    test('reads cues with hh:mm:ss.mmm and mm:ss.mmm timestamps', () {
      const vtt = '''
WEBVTT

00:00:01.000 --> 00:00:03.500
Hello there.

01:02.250 --> 01:04.000
Second cue
on two lines

1:00:00.001 --> 1:00:01.000
Past the hour
''';
      expect(flat(parseWebVtt(vtt)), [
        (1000, 3500, null, 'Hello there.'),
        (62250, 64000, null, 'Second cue on two lines'),
        (3600001, 3601000, null, 'Past the hour'),
      ]);
    });

    test('takes the speaker from a voice span and strips other tags', () {
      const vtt = '''
WEBVTT - a title

cue-1
00:00:01.000 --> 00:00:02.000 align:start position:0%
<v Ana Pérez>Hello <i>there</i>, <b>friend</b>&amp;co</v>

00:00:03.000 --> 00:00:04.000
<v.loud Bob>Loud</v> <c.yellow>words</c> <00:00:03.500>here
''';
      expect(flat(parseWebVtt(vtt)), [
        (1000, 2000, 'Ana Pérez', 'Hello there, friend&co'),
        (3000, 4000, 'Bob', 'Loud words here'),
      ]);
    });

    test('ignores NOTE, STYLE and REGION blocks and the header', () {
      const vtt = '''
﻿WEBVTT
Kind: captions

NOTE this is a comment
00:00:09.000 --> 00:00:09.500 not a cue

STYLE
::cue { color: red }

REGION
id:r1

00:00:01.000 --> 00:00:02.000
Only this one
''';
      expect(flat(parseWebVtt(vtt)), [(1000, 2000, null, 'Only this one')]);
    });

    test('handles CRLF and keeps cues in time order', () {
      const vtt =
          'WEBVTT\r\n\r\n00:00:05.000 --> 00:00:06.000\r\nlater\r\n\r\n'
          '00:00:01.000 --> 00:00:02.000\r\nearlier\r\n';
      expect(flat(parseWebVtt(vtt)).map((e) => e.$4), ['earlier', 'later']);
    });

    test('never throws on malformed input', () {
      for (final bad in [
        '',
        'WEBVTT',
        'not vtt at all',
        'WEBVTT\n\n00:00:01.000 --> nonsense\ntext',
        'WEBVTT\n\n--> \n\n-->\nx',
        'WEBVTT\n\n99:99:99.999 --> 00:00:01.000\nx\n\n<v >\n',
        '\u0000\u0001￿',
      ]) {
        expect(() => parseWebVtt(bad), returnsNormally, reason: bad);
      }
      expect(parseWebVtt('WEBVTT\n\n00:00:01.000 --> nonsense\ntext'), isEmpty);
      expect(
        parseWebVtt('WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n<i></i>'),
        isEmpty,
      );
    });
  });

  group('SubRip', () {
    test('reads index, hh:mm:ss,mmm times and multi-line text', () {
      const srt = '''
1
00:00:01,000 --> 00:00:02,500
First <i>line</i>
second {\\an8}line

2
01:02:03,004 --> 01:02:05,000
Tom &amp; Jerry
''';
      expect(flat(parseSrt(srt)), [
        (1000, 2500, null, 'First line second line'),
        (3723004, 3725000, null, 'Tom & Jerry'),
      ]);
    });

    test('works without indexes, with CRLF and a BOM', () {
      const srt =
          '﻿00:00:01,000 --> 00:00:02,000\r\nA\r\n\r\n'
          '00:00:03,000 --> 00:00:04,000\r\nB\r\n';
      expect(flat(parseSrt(srt)).map((e) => e.$4), ['A', 'B']);
    });

    test('never throws on malformed input', () {
      for (final bad in ['', '1\n', '1\n00:00 --> x\nhi', 'a\n\nb\n\nc']) {
        expect(() => parseSrt(bad), returnsNormally, reason: bad);
        expect(parseSrt(bad), isEmpty, reason: bad);
      }
    });
  });

  group('Podcasting 2.0 JSON', () {
    test('reads segments with speaker, times in seconds', () {
      const json = '''
{"version":"1.0.0","segments":[
 {"speaker":"Ana","startTime":0,"endTime":4.5,"body":"Welcome to the show."},
 {"speaker":"Bob","startTime":5.25,"endTime":9,"body":"Thanks for having me."}
]}''';
      expect(flat(parseJsonTranscript(json)), [
        (0, 4500, 'Ana', 'Welcome to the show.'),
        (5250, 9000, 'Bob', 'Thanks for having me.'),
      ]);
    });

    test('merges word-level segments into sentences by speaker', () {
      const json = '''
{"segments":[
 {"speaker":"Ana","startTime":0.0,"endTime":0.4,"body":"Hello"},
 {"speaker":"Ana","startTime":0.4,"endTime":0.8,"body":"there."},
 {"speaker":"Ana","startTime":0.9,"endTime":1.2,"body":"How"},
 {"speaker":"Ana","startTime":1.2,"endTime":1.5,"body":"are"},
 {"speaker":"Ana","startTime":1.5,"endTime":1.9,"body":"you?"},
 {"speaker":"Bob","startTime":2.0,"endTime":2.3,"body":"Fine"},
 {"speaker":"Bob","startTime":2.3,"endTime":2.6,"body":"thanks"}
]}''';
      expect(flat(parseJsonTranscript(json)), [
        (0, 800, 'Ana', 'Hello there.'),
        (900, 1900, 'Ana', 'How are you?'),
        (2000, 2600, 'Bob', 'Fine thanks'),
      ]);
    });

    test('a long silence starts a new line even without punctuation', () {
      const json = '''
{"segments":[
 {"startTime":0,"endTime":1,"body":"one"},
 {"startTime":1,"endTime":2,"body":"two"},
 {"startTime":30,"endTime":31,"body":"three"}
]}''';
      expect(flat(parseJsonTranscript(json)), [
        (0, 2000, null, 'one two'),
        (30000, 31000, null, 'three'),
      ]);
    });

    test('segments that are already phrases are not merged', () {
      const json = '''
{"segments":[
 {"startTime":0,"endTime":3,"body":"this is the first caption line"},
 {"startTime":3,"endTime":6,"body":"and this is the second caption line"}
]}''';
      expect(flat(parseJsonTranscript(json)).map((e) => e.$4), [
        'this is the first caption line',
        'and this is the second caption line',
      ]);
    });

    test('does not glue punctuation segments with a space before them', () {
      const json = '''
{"segments":[
 {"startTime":0,"endTime":1,"body":"well"},
 {"startTime":1,"endTime":1.1,"body":","},
 {"startTime":1.1,"endTime":2,"body":" yes."}
]}''';
      expect(flat(parseJsonTranscript(json)).single.$4, 'well, yes.');
    });

    test('tolerates string numbers and drops unusable segments', () {
      const json = '''
{"segments":[
 {"startTime":"1.5","endTime":"2","body":"ok."},
 {"startTime":null,"body":"no time."},
 {"startTime":3,"body":""},
 {"startTime":-1,"body":"negative."},
 "junk",
 {"startTime":4,"endTime":3,"body":"end before start."}
]}''';
      expect(flat(parseJsonTranscript(json)), [
        (1500, 2000, null, 'ok.'),
        (4000, null, null, 'end before start.'),
      ]);
    });

    test('never throws on malformed input', () {
      for (final bad in [
        '',
        'null',
        '[]',
        '{}',
        '{"segments":"x"}',
        '{"segments":[1,2]}',
        '{broken',
        '{"segments":[{"startTime":1e999,"body":"x"}]}',
      ]) {
        expect(() => parseJsonTranscript(bad), returnsNormally, reason: bad);
        expect(parseJsonTranscript(bad), isEmpty, reason: bad);
      }
    });
  });

  group('static text', () {
    test('HTML becomes text: tags stripped, entities decoded, never kept', () {
      const html = '''
<!doctype html><html><head><title>T</title><style>p{color:red}</style>
<script>alert("x")</script></head>
<body><!-- hidden -->
<h1>Episode &amp; notes</h1>
<p>First <b>para</b> &lt;ok&gt; &#8212; &#x41; caf&eacute;&nbsp;done</p>
<p>Second<br>line</p>
<ul><li>one</li><li>two</li></ul>
</body></html>''';
      final segments = parseHtmlTranscript(html);
      final text = segments.map((s) => s.text).join('\n');
      // Only the decoded text of the source is left ("<ok>" was an entity).
      for (final tag in ['<p>', '<b>', '<h1', '<ul', '<br', '<li', '<!--']) {
        expect(text, isNot(contains(tag)));
      }
      expect(text, isNot(contains('alert')));
      expect(text, isNot(contains('color')));
      expect(text, isNot(contains('hidden')));
      expect(segments.map((s) => s.text), [
        'Episode & notes',
        'First para <ok> — A café done',
        'Second\nline',
        'one',
        'two',
      ]);
    });

    test('an entity is decoded once and bad ones are left alone', () {
      final text = parseHtmlTranscript(
        '<p>&amp;lt; &#xD800; &#99999999; &bogus; 1 < 2</p>',
      ).single.text;
      expect(text, '&lt; &#xD800; &#99999999; &bogus; 1 < 2');
    });

    test('plain text keeps paragraphs and lines', () {
      final segments = parsePlainTranscript(
        '﻿Line one\nline two\n\n\n  Paragraph two  \r\n\r\nthree',
      );
      expect(segments.map((s) => s.text), [
        'Line one\nline two',
        'Paragraph two',
        'three',
      ]);
    });

    test('empty or tag-only input is no text', () {
      expect(parseHtmlTranscript('<p> </p><br>'), isEmpty);
      expect(parsePlainTranscript('  \n\n '), isEmpty);
    });
  });

  group('parseTranscript', () {
    test('timed formats are synced, HTML and text are static', () {
      final vtt = parseTranscript(
        utf8.encode('WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHi'),
        TranscriptFormat.vtt,
      );
      expect(vtt.synced, isTrue);
      expect(vtt.segments, hasLength(1));
      final html = parseTranscript(
        utf8.encode('<p>Hi</p>'),
        TranscriptFormat.html,
      );
      expect(html.synced, isFalse);
      expect(html.segments.single.text, 'Hi');
      expect(
        parseTranscript(utf8.encode('Hi'), TranscriptFormat.text).synced,
        isFalse,
      );
    });

    test('a timed file with no usable cue is empty, never an exception', () {
      for (final format in TranscriptFormat.values) {
        final result = parseTranscript([0xFF, 0xFE, 0x00, 0xC3, 0x28], format);
        expect(result.segments, isA<List<TranscriptSegment>>());
      }
      expect(
        parseTranscript(utf8.encode('garbage'), TranscriptFormat.vtt).segments,
        isEmpty,
      );
    });

    test('invalid UTF-8 is replaced, not fatal', () {
      final result = parseTranscript([
        ...utf8.encode('Caf'),
        0xC3,
        0x28,
        ...utf8.encode(' ok'),
      ], TranscriptFormat.text);
      expect(result.segments.single.text, contains('ok'));
    });
  });

  group('review fixes', () {
    test('VTT does not treat a later cue identifier as a header', () {
      const source =
          'WEBVTT\r\n\r\nWEBVTT-intro\r\n'
          '00:01.000 --> 00:00:02.000 align:start\r\n'
          '<v Ada>One &amp; two</v>\r\n';
      expect(flat(parseWebVtt(source)), [(1000, 2000, 'Ada', 'One & two')]);
    });

    test('SRT skips a malformed end token and keeps the next block', () {
      const source =
          '﻿1\r\n00:00:01,000 --> 00:00:02,000oops\r\nBad\r\n\r\n'
          '2\r\n00:00:03,000 --> 00:00:04,000\r\nGood\r\n';
      expect(flat(parseSrt(source)), [(3000, 4000, null, 'Good')]);
    });

    test('HTML does not end a script inside a quoted attribute', () {
      const source =
          '<script data-note="> </script>">hidden()</script>'
          '<p>visible &amp;lt;</p>';
      expect(parseHtmlTranscript(source).map((s) => s.text), ['visible &lt;']);
    });

    test('HTML drops style and title content, keeps text around tags', () {
      const source =
          '<title>T</title><style>p > a { x: "</p>" }</style>'
          '<p class=\'a>b\'>one<script/>two</p><!doctype x><p>three';
      expect(parseHtmlTranscript(source).map((s) => s.text), [
        'onetwo',
        'three',
      ]);
    });

    test('an unterminated tag or comment ends the text there', () {
      expect(parseHtmlTranscript('<p>kept</p><p class="x').map((s) => s.text), [
        'kept',
      ]);
      expect(parseHtmlTranscript('<p>kept</p><!-- open').map((s) => s.text), [
        'kept',
      ]);
    });

    test('a VTT voice tag needs whitespace before the name', () {
      const source = 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n<vx Ada>Hi</vx>';
      expect(flat(parseWebVtt(source)), [(1000, 2000, null, 'Hi')]);
    });
  });

  group('pathological input is parsed in linear time', () {
    const size = 5 * 1024 * 1024;
    const cue = 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n';

    String repeat(String unit) => unit * (size ~/ unit.length);

    void fast(String name, String Function() make, void Function(String) run) {
      test(name, () {
        final input = make();
        final watch = Stopwatch()..start();
        run(input);
        // Linear work takes well under 2 s locally; the quadratic parser
        // this guards against took over 30 s per case. The bound leaves room
        // for slow CI runners while still catching that regression.
        expect(
          watch.elapsed,
          lessThan(const Duration(seconds: 15)),
          reason: name,
        );
      });
    }

    for (final unit in ['<', '<v ', '<v.', '<v a', '<v.a b', '<c.', '<00:00']) {
      fast(
        'VTT cue text of ${unit.replaceAll('\n', ' ')}',
        () => cue + repeat(unit),
        parseWebVtt,
      );
    }
    for (final unit in ['\n', '\n \t', ' \n', '\r\n', '\n\n \n']) {
      fast(
        'VTT blocks of ${unit.codeUnits}',
        () => 'WEBVTT\n\n${repeat(unit)}',
        parseWebVtt,
      );
      fast(
        'plain text of ${unit.codeUnits}',
        () => repeat(unit),
        parsePlainTranscript,
      );
      fast('SRT blocks of ${unit.codeUnits}', () => repeat(unit), parseSrt);
    }
    fast(
      'SRT style overrides never closed',
      () => '1\n00:00:01,000 --> 00:00:02,000\n${repeat('{\\')}',
      parseSrt,
    );
    fast(
      'SRT many timing-like lines',
      () => repeat('00:00:01,000 --> 00:00:0\n'),
      parseSrt,
    );
    fast(
      'VTT many timing-like lines',
      () => repeat('00:00:01.000 --> 00:00:0\n'),
      parseWebVtt,
    );
    fast('VTT a line of spaces', () => cue + repeat(' '), parseWebVtt);
    for (final unit in [
      '<',
      '<a ',
      '<a "',
      "<a '",
      '<!--',
      '<!',
      '</',
      '</a ',
      '<script>',
      '<script ',
      '<p>',
      '<br>',
      '&',
      '&amp;',
      '&#',
    ]) {
      fast('HTML of $unit', () => repeat(unit), parseHtmlTranscript);
    }
    fast(
      'HTML script never closed',
      () => '<script>${repeat('</scrip ')}',
      parseHtmlTranscript,
    );
    fast(
      'plain text, one huge paragraph',
      () => repeat('word '),
      parsePlainTranscript,
    );
    fast(
      'plain text, one huge unbroken word',
      () => repeat('x'),
      parsePlainTranscript,
    );
    fast(
      'HTML, one huge paragraph',
      () => '<p>${repeat('word ')}</p>',
      parseHtmlTranscript,
    );
    fast(
      'JSON, one huge body',
      () => '{"segments":[{"startTime":0,"body":"${repeat('a. ')}"}]}',
      parseJsonTranscript,
    );
    fast(
      'JSON, a very long list of word segments',
      () =>
          '{"segments":[${repeat('{"startTime":1,"body":"a"},')}{"startTime":2,"body":"b"}]}',
      parseJsonTranscript,
    );
    fast('JSON, deep nesting', () => repeat('['), parseJsonTranscript);
  });
}
