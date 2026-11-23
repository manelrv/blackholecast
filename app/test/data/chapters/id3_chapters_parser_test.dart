import 'dart:typed_data';

import 'package:blackholecast/data/chapters/id3_chapters_parser.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/id3_builder.dart';

void main() {
  group('ID3v2.3', () {
    test('reads CHAP frames with their title, link and times', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 60000, title: 'Intro'),
        chapFrame(
          'c2',
          60000,
          125500,
          title: 'Interview',
          url: 'https://example.com/guest',
        ),
        chapFrame('c3', 125500, 0xffffffff, title: 'Outro'),
      ]);
      final chapters = parseId3Chapters(tag);
      expect(chapters.map((c) => c.title), ['Intro', 'Interview', 'Outro']);
      expect(chapters[1].start, const Duration(seconds: 60));
      expect(chapters[1].end, const Duration(milliseconds: 125500));
      expect(chapters[1].url, Uri.parse('https://example.com/guest'));
      expect(chapters[0].url, isNull);
      expect(chapters[0].imageUrl, isNull);
    });

    test('follows the top-level CTOC: hidden chapters are left out', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: 'A'),
        chapFrame('c2', 1000, 2000, title: 'Not in the table'),
        chapFrame('c3', 2000, 3000, title: 'C'),
        ctocFrame('toc', ['c1', 'c3', 'missing']),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A', 'C']);
    });

    test('without a CTOC every CHAP is listed, ordered by start', () {
      final tag = id3Tag([
        chapFrame('b', 5000, 6000, title: 'B'),
        chapFrame('a', 0, 5000, title: 'A'),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A', 'B']);
    });

    test('nested CTOCs are flattened; loops and a second root are ignored', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: 'A'),
        chapFrame('c2', 1000, 2000, title: 'B'),
        chapFrame('c3', 2000, 3000, title: 'C'),
        ctocFrame('toc', ['c1', 'sub', 'toc']),
        ctocFrame('sub', ['c2'], topLevel: false),
        ctocFrame('other', ['c3']),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A', 'B']);
    });

    test('a CTOC that lists nothing we have falls back to every CHAP', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: 'A'),
        ctocFrame('toc', ['nope']),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A']);
    });

    test('titles in every ID3 text encoding', () {
      final tag = id3Tag([
        for (var e = 0; e < 4; e++)
          id3Frame(
            'CHAP',
            chapData(
              'c$e',
              e * 1000,
              e * 1000 + 999,
              subframes: [id3Frame('TIT2', id3Text('Año $e', encoding: e))],
            ),
          ),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), [
        'Año 0',
        'Año 1',
        'Año 2',
        'Año 3',
      ]);
    });

    test('padding after the frames is fine', () {
      final tag = id3Tag([chapFrame('c1', 0, 1000, title: 'A')], padding: 64);
      expect(parseId3Chapters(tag), hasLength(1));
    });

    test('skips the extended header', () {
      final ext = [0, 0, 0, 6, 0, 0, 0, 0, 0, 0];
      final tag = id3Tag(
        const [],
        flags: 0x40,
        body: [
          ...ext,
          ...chapFrame('c1', 0, 1000, title: 'A'),
        ],
      );
      expect(parseId3Chapters(tag).map((c) => c.title), ['A']);
    });

    test('undoes tag-level unsynchronisation', () {
      // 0xFF in the start time (65535 ms is 0x0000FFFF) and in the title.
      final frames = [
        ...chapFrame('c1', 0, 1000, title: 'A'),
        ...chapFrame('c2', 0x0000ffff, 0x00010000, title: 'B'),
      ];
      final tag = id3Tag(const [], flags: 0x80, body: unsynchronise(frames));
      final chapters = parseId3Chapters(tag);
      expect(chapters.map((c) => c.title), ['A', 'B']);
      expect(chapters[1].start, const Duration(milliseconds: 65535));
    });

    test('a frame that is compressed or encrypted is skipped', () {
      final tag = id3Tag([
        id3Frame(
          'CHAP',
          chapData('x', 0, 1000),
          flags: 0x0080, // compression
        ),
        id3Frame('CHAP', chapData('y', 0, 1000), flags: 0x0040), // encryption
        chapFrame('c1', 0, 1000, title: 'A'),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A']);
    });
  });

  test('a v2.4 footer flag requires the whole footer', () {
    final tag = id3Tag(
      [chapFrame('intro', 0, 3000, title: 'Intro', major: 4)],
      major: 4,
      flags: 0x10,
    );
    final footer = [0x33, 0x44, 0x49, ...tag.sublist(3, 10)];
    expect(parseId3Chapters([...tag, ...footer]).single.title, 'Intro');
    expect(parseId3Chapters([...tag, ...footer.take(9)]), isEmpty);
    expect(parseId3Chapters([...tag, ...List.filled(10, 0)]), isEmpty);
    // A footer that does not repeat the header is not a footer.
    final wrongSize = [...footer]..[9] ^= 1;
    expect(parseId3Chapters([...tag, ...wrongSize]), isEmpty);
    final wrongVersion = [...footer]..[3] = 3;
    expect(parseId3Chapters([...tag, ...wrongVersion]), isEmpty);
  });

  test('ordered CTOC controls chapter presentation order', () {
    final bytes = id3Tag([
      chapFrame('a', 0, 3000, title: 'A'),
      chapFrame('b', 3000, 6000, title: 'B'),
      ctocFrame('toc', ['b', 'a']),
    ]);
    expect(parseId3Chapters(bytes).map((c) => c.title), ['B', 'A']);
  });

  test('an unordered CTOC is listed by start', () {
    final bytes = id3Tag([
      chapFrame('a', 0, 3000, title: 'A'),
      chapFrame('b', 3000, 6000, title: 'B'),
      ctocFrame('toc', ['b', 'a'], ordered: false),
    ]);
    expect(parseId3Chapters(bytes).map((c) => c.title), ['A', 'B']);
  });

  test('unordered root selects only listed chapters, sorted by start', () {
    final bytes = id3Tag([
      chapFrame('a', 0, 3000, title: 'A'),
      chapFrame('b', 3000, 6000, title: 'B'),
      chapFrame('c', 6000, 9000, title: 'C'),
      ctocFrame('toc', ['b', 'a'], ordered: false),
    ]);
    expect(parseId3Chapters(bytes).map((c) => c.title), ['A', 'B']);
  });

  test('UTF-16BE BOM decodes after a v2.4 extended header', () {
    final title = id3Frame('TIT2', [1, 0xfe, 0xff, 0, 0xe9], major: 4);
    final chapter = chapFrame('a', 0, 1000, extra: [title], major: 4);
    final input = id3Tag(
      [],
      major: 4,
      flags: 0x40,
      body: [0, 0, 0, 6, 1, 0, ...chapter],
    );
    expect(parseId3Chapters(input).single.title, 'é');
  });

  group('ID3v2.4', () {
    test('reads chapters with syncsafe frame sizes', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: 'Héllo', major: 4),
        chapFrame(
          'c2',
          1000,
          2000,
          title: 'Wörld',
          url: 'http://a.example/',
          major: 4,
        ),
        ctocFrame('toc', ['c1', 'c2'], major: 4),
      ], major: 4);
      final chapters = parseId3Chapters(tag);
      expect(chapters.map((c) => c.title), ['Héllo', 'Wörld']);
      expect(chapters[1].url, Uri.parse('http://a.example/'));
    });

    test('a frame larger than 127 bytes needs the syncsafe size', () {
      final title = 'T' * 300;
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: title, major: 4),
      ], major: 4);
      expect(parseId3Chapters(tag).single.title, title);
    });

    test('skips the extended header, the footer is not part of the size', () {
      final ext = [0, 0, 0, 6, 1, 0];
      final tag = id3Tag(
        const [],
        major: 4,
        flags: 0x40 | 0x10,
        body: [
          ...ext,
          ...chapFrame('c1', 0, 1000, title: 'A', major: 4),
        ],
      );
      final withFooter = Uint8List.fromList([
        ...tag,
        ...'3DI'.codeUnits,
        4,
        0,
        0x50,
        0,
        0,
        0,
        tag.length - 10,
      ]);
      expect(parseId3Chapters(withFooter).map((c) => c.title), ['A']);
    });

    test('frame-level unsynchronisation and data length indicator', () {
      final data = chapData(
        'c1',
        0x0000ffff,
        0x00010000,
        subframes: [id3Frame('TIT2', id3Text('A'), major: 4)],
      );
      final unsynced = unsynchronise(data);
      final withLength = [
        0, 0, 0, data.length & 0x7f | (data.length & 0x3f80), // syncsafe length
        ...unsynced,
      ];
      // 0b0000_0011: unsynchronisation + data length indicator.
      final frame = id3Frame('CHAP', withLength, major: 4, flags: 0x0003);
      final tag = id3Tag([frame], major: 4);
      final chapters = parseId3Chapters(tag);
      expect(chapters.single.title, 'A');
      expect(chapters.single.start, const Duration(milliseconds: 65535));
    });
  });

  group('id3TagLength', () {
    test('is the header plus the declared size', () {
      final tag = id3Tag([chapFrame('c1', 0, 1000, title: 'A')]);
      expect(id3TagLength(tag), tag.length);
      expect(id3TagLength(tag.sublist(0, 10)), tag.length);
    });

    test('counts the footer', () {
      final tag = id3Tag(const [], major: 4, flags: 0x10, padding: 20);
      expect(id3TagLength(tag), 10 + 20 + 10);
    });

    test('is null when there is no valid header', () {
      expect(id3TagLength(const []), isNull);
      expect(id3TagLength(const [1, 2, 3]), isNull);
      expect(id3TagLength('ID3'.codeUnits), isNull);
      expect(id3TagLength([...'XYZ'.codeUnits, 3, 0, 0, 0, 0, 0, 10]), isNull);
      // A size byte with the high bit set is not syncsafe.
      expect(
        id3TagLength([...'ID3'.codeUnits, 3, 0, 0, 0x80, 0, 0, 0]),
        isNull,
      );
      // ID3v2.2 and unknown versions are not read.
      expect(id3TagLength([...'ID3'.codeUnits, 2, 0, 0, 0, 0, 0, 10]), isNull);
      expect(id3TagLength([...'ID3'.codeUnits, 5, 0, 0, 0, 0, 0, 10]), isNull);
    });
  });

  group('defensive', () {
    test('only parses when the whole tag is present', () {
      final tag = id3Tag([chapFrame('c1', 0, 1000, title: 'A')]);
      expect(parseId3Chapters(tag), hasLength(1));
      expect(parseId3Chapters(tag.sublist(0, tag.length - 1)), isEmpty);
      expect(parseId3Chapters(id3Tag(const [], declaredSize: 5000)), isEmpty);
    });

    test('bytes after the tag (the audio) are ignored', () {
      final tag = id3Tag([chapFrame('c1', 0, 1000, title: 'A')]);
      final file = Uint8List.fromList([...tag, 0xff, 0xfb, 0x90, 0x00]);
      expect(parseId3Chapters(file), hasLength(1));
    });

    test('a frame that runs past the tag gives no chapters', () {
      final good = chapFrame('c1', 0, 1000, title: 'A');
      final bad = [...'CHAP'.codeUnits, 0, 0, 0xff, 0xff, 0, 0, 1, 2, 3];
      expect(
        parseId3Chapters(id3Tag(const [], body: [...good, ...bad])),
        isEmpty,
      );
    });

    test('a CHAP too short for its fields is ignored', () {
      final tag = id3Tag([
        id3Frame('CHAP', [0x61, 0, 0, 0]),
        chapFrame('c1', 0, 1000, title: 'A'),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A']);
    });

    test('a link that is not http(s) is dropped', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: 'A', url: 'javascript:alert(1)'),
        chapFrame('c2', 1000, 2000, title: 'B', url: 'file:///etc/passwd'),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.url), [null, null]);
    });

    test('an end that is not after the start is dropped', () {
      final tag = id3Tag([
        chapFrame('c1', 5000, 5000, title: 'A'),
        chapFrame('c2', 6000, 100, title: 'B'),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.end), [null, null]);
    });

    test('two chapters with the same start keep the first', () {
      final tag = id3Tag([
        chapFrame('c1', 0, 1000, title: 'A'),
        chapFrame('c2', 0, 1000, title: 'B'),
      ]);
      expect(parseId3Chapters(tag).map((c) => c.title), ['A']);
    });

    test('at most 2000 chapters are kept', () {
      final tag = id3Tag([
        for (var i = 0; i < 2100; i++)
          chapFrame('c$i', i * 10, i * 10 + 5, title: 'c$i'),
      ]);
      expect(parseId3Chapters(tag), hasLength(2000));
    });

    test('garbage never throws', () {
      final noise = Uint8List.fromList([
        for (var i = 0; i < 4000; i++) (i * 7919 + 13) & 0xff,
      ]);
      final inputs = <List<int>>[
        const [],
        noise,
        Uint8List(20),
        [...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, 30, ...noise.take(30)],
        [...'ID3'.codeUnits, 4, 0, 0x80, 0, 0, 0, 30, ...noise.take(30)],
        id3Tag(
          const [],
          body: [...'CHAP'.codeUnits, 0, 0, 0, 4, 0, 0, 9, 9, 9, 9],
        ),
        id3Tag(
          const [],
          body: [...'CHAP'.codeUnits, 0x7f, 0x7f, 0x7f, 0x7f, 0, 0],
        ),
        id3Tag(const [], body: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]),
      ];
      for (final input in inputs) {
        expect(parseId3Chapters(input), isEmpty);
      }
    });
  });
}
