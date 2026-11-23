import 'dart:convert';

import 'package:blackholecast/data/chapters/json_chapters_parser.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> bytes(String json) => utf8.encode(json);

void main() {
  test('reads a Podcasting 2.0 chapters document', () {
    final chapters = parseJsonChapters(
      bytes('''
{
  "version": "1.2.0",
  "chapters": [
    {"startTime": 0, "title": "Intro"},
    {"startTime": 90.5, "endTime": 200, "title": "News",
     "img": "https://example.com/news.jpg", "url": "https://example.com/news"},
    {"startTime": 300, "title": "Outro"}
  ]
}'''),
    );
    expect(chapters.map((c) => c.title), ['Intro', 'News', 'Outro']);
    expect(chapters[1].start, const Duration(milliseconds: 90500));
    expect(chapters[1].end, const Duration(seconds: 200));
    expect(chapters[1].imageUrl, Uri.parse('https://example.com/news.jpg'));
    expect(chapters[1].url, Uri.parse('https://example.com/news'));
    expect(chapters[0].end, isNull);
    expect(chapters[0].imageUrl, isNull);
    expect(chapters[0].url, isNull);
  });

  test('leaves out entries with toc false, keeps toc true', () {
    final chapters = parseJsonChapters(
      bytes('''
{"chapters": [
  {"startTime": 0, "title": "A"},
  {"startTime": 10, "title": "Hidden", "toc": false},
  {"startTime": 20, "title": "B", "toc": true}
]}'''),
    );
    expect(chapters.map((c) => c.title), ['A', 'B']);
  });

  test('sorts by start and keeps the first of two with the same start', () {
    final chapters = parseJsonChapters(
      bytes('''
{"chapters": [
  {"startTime": 50, "title": "C"},
  {"startTime": 0, "title": "A"},
  {"startTime": 50, "title": "C again"},
  {"startTime": 10, "title": "B"}
]}'''),
    );
    expect(chapters.map((c) => c.title), ['A', 'B', 'C']);
  });

  test('an unusable end time is dropped', () {
    final chapters = parseJsonChapters(
      bytes('''
{"chapters": [
  {"startTime": 10, "endTime": 5, "title": "A"},
  {"startTime": 20, "endTime": "x", "title": "B"}
]}'''),
    );
    expect(chapters.map((c) => c.end), [null, null]);
  });

  test('image and link must be absolute http(s) URLs', () {
    final chapters = parseJsonChapters(
      bytes('''
{"chapters": [
  {"startTime": 0, "title": "A", "img": "javascript:alert(1)",
   "url": "file:///etc/passwd"},
  {"startTime": 1, "title": "B", "img": "/relative.jpg", "url": "ftp://x.example/a"},
  {"startTime": 2, "title": "C", "img": 5, "url": ["https://x.example"]},
  {"startTime": 3, "title": "D", "img": "http://ok.example/a.png"}
]}'''),
    );
    expect(chapters.map((c) => c.imageUrl), [
      null,
      null,
      null,
      Uri.parse('http://ok.example/a.png'),
    ]);
    expect(chapters.map((c) => c.url), [null, null, null, null]);
  });

  test('a missing or odd title becomes empty, text is trimmed', () {
    final chapters = parseJsonChapters(
      bytes('''
{"chapters": [
  {"startTime": 0},
  {"startTime": 1, "title": 7},
  {"startTime": 2, "title": "  Padded  "}
]}'''),
    );
    expect(chapters.map((c) => c.title), ['', '', 'Padded']);
  });

  test('a very long title is shortened', () {
    final chapters = parseJsonChapters(
      bytes('{"chapters":[{"startTime":0,"title":"${'x' * 5000}"}]}'),
    );
    expect(chapters.single.title.length, lessThanOrEqualTo(300));
  });

  test('entries without a usable start are skipped', () {
    final chapters = parseJsonChapters(
      bytes('''
{"chapters": [
  "text",
  null,
  [1, 2],
  {"title": "no start"},
  {"startTime": "12", "title": "string start"},
  {"startTime": -1, "title": "negative"},
  {"startTime": 1e300, "title": "huge"},
  {"startTime": 5, "title": "good"}
]}'''),
    );
    expect(chapters.map((c) => c.title), ['good']);
  });

  test('at most 2000 chapters are kept', () {
    final list = [
      for (var i = 0; i < 2500; i++) '{"startTime": $i, "title": "c$i"}',
    ].join(',');
    final chapters = parseJsonChapters(bytes('{"chapters":[$list]}'));
    expect(chapters, hasLength(2000));
    expect(chapters.first.title, 'c0');
  });

  test('malformed input gives no chapters and never throws', () {
    final inputs = <List<int>>[
      const [],
      bytes(''),
      bytes('not json'),
      bytes('{"chapters": ['),
      bytes('[]'),
      bytes('"text"'),
      bytes('null'),
      bytes('{}'),
      bytes('{"chapters": {}}'),
      bytes('{"chapters": "x"}'),
      bytes('{"chapters": []}'),
      [0xff, 0xfe, 0x00, 0x80, 0x81],
      bytes('[' * 100000),
    ];
    for (final input in inputs) {
      expect(parseJsonChapters(input), isEmpty);
    }
  });

  test('a UTF-8 byte order mark and invalid bytes are tolerated', () {
    final withBom = [
      0xef,
      0xbb,
      0xbf,
      ...bytes('{"chapters":[{"startTime":0,"title":"Ñ"}]}'),
    ];
    expect(parseJsonChapters(withBom).single.title, 'Ñ');
    final bad = [
      ...bytes('{"chapters":[{"startTime":0,"title":"a'),
      0xff,
      ...bytes('b"}]}'),
    ];
    expect(parseJsonChapters(bad), hasLength(1));
  });
}
