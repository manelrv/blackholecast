/// Transcript parsers (S14), pure Dart and defensive: nothing here throws,
/// malformed input is no segments. Built from the public WebVTT, SubRip and
/// Podcasting 2.0 transcript (JSON) formats; HTML and plain text give static
/// paragraphs (HTML is never rendered: only its text is kept).
library;

import 'dart:convert';

import '../../domain/transcript.dart';

/// Most segments kept from one file.
const _maxSegments = 100000;

/// A static paragraph longer than this is split, so one huge block of text
/// does not become one huge widget.
const _maxParagraphChars = 2000;

/// Two word-level JSON segments farther apart than this are not one line.
const _mergeGap = Duration(seconds: 2);

/// A merged JSON line stops growing past this many characters.
const _mergeMaxChars = 200;

/// Decodes a transcript file: UTF-8 (invalid bytes replaced), BOM dropped.
String decodeTranscriptText(List<int> bytes) =>
    _stripBom(utf8.decode(bytes, allowMalformed: true));

/// Parses [bytes] as [format]. Never throws: a file with no usable text is a
/// transcript without segments.
Transcript parseTranscript(List<int> bytes, TranscriptFormat format) {
  var segments = const <TranscriptSegment>[];
  try {
    final text = decodeTranscriptText(bytes);
    segments = switch (format) {
      TranscriptFormat.vtt => parseWebVtt(text),
      TranscriptFormat.json => parseJsonTranscript(text),
      TranscriptFormat.srt => parseSrt(text),
      TranscriptFormat.html => parseHtmlTranscript(text),
      TranscriptFormat.text => parsePlainTranscript(text),
    };
  } catch (_) {
    // No segments.
  }
  return Transcript(segments: segments, synced: format.timed);
}

String _stripBom(String text) =>
    text.startsWith('﻿') ? text.substring(1) : text;

String _normalizeNewlines(String text) =>
    _stripBom(text).replaceAll('\r\n', '\n').replaceAll('\r', '\n');

// --- WebVTT and SubRip ---

/// WebVTT: cues with `hh:mm:ss.mmm` or `mm:ss.mmm` times, an optional
/// identifier line, cue settings after the end time; the first `<v Name>` voice
/// span gives the speaker, every other tag is dropped; `NOTE`, `STYLE` and
/// `REGION` blocks and the header are ignored.
List<TranscriptSegment> parseWebVtt(String text) =>
    _parseCues(text, voices: true);

/// SubRip: an index line (optional), `hh:mm:ss,mmm --> hh:mm:ss,mmm`, text.
List<TranscriptSegment> parseSrt(String text) =>
    _parseCues(text, voices: false);

final _cueLine = RegExp(r'^\s*([\d:.,]+)\s*-->\s*([\d:.,]+)');
final _timestamp = RegExp(r'^(?:(\d{1,5}):)?(\d{1,2}):(\d{2})[.,](\d{1,3})$');
final _skippedBlock = RegExp(r'^(NOTE|STYLE|REGION)(\s|$)');
final _voice = RegExp(r'<v(?:\.[^\s>]*)*[ \t]+([^>]*)>');
final _anyTag = RegExp(r'<[^>]*>');
final _styleOverride = RegExp(r'\{\\[^}]*\}');

Duration? _parseTimestamp(String value) {
  final m = _timestamp.firstMatch(value);
  if (m == null) return null;
  final hours = int.parse(m[1] ?? '0');
  final minutes = int.parse(m[2]!);
  final seconds = int.parse(m[3]!);
  if (minutes > 59 || seconds > 59) return null;
  final millis = int.parse(m[4]!.padRight(3, '0'));
  return Duration(
    hours: hours,
    minutes: minutes,
    seconds: seconds,
    milliseconds: millis,
  );
}

List<TranscriptSegment> _parseCues(String text, {required bool voices}) {
  try {
    final out = <TranscriptSegment>[];
    for (final block in _normalizeNewlines(text).split(RegExp(r'\n\s*\n'))) {
      if (out.length >= _maxSegments) break;
      final lines = block.split('\n');
      while (lines.isNotEmpty && lines.first.trim().isEmpty) {
        lines.removeAt(0);
      }
      if (lines.isEmpty) continue;
      final first = lines.first.trimLeft();
      if (voices &&
          (first.startsWith('WEBVTT') || _skippedBlock.hasMatch(first))) {
        continue;
      }
      // The timing line is the first line, or the second after an identifier.
      var at = -1;
      for (var i = 0; i < lines.length && i < 2; i++) {
        if (_cueLine.hasMatch(lines[i])) {
          at = i;
          break;
        }
      }
      if (at < 0) continue;
      final m = _cueLine.firstMatch(lines[at])!;
      final start = _parseTimestamp(m[1]!);
      final end = _parseTimestamp(m[2]!);
      if (start == null || end == null) continue;
      var body = lines.skip(at + 1).join('\n');
      String? speaker;
      if (voices) {
        final name = _voice.firstMatch(body)?[1]?.trim();
        if (name != null && name.isNotEmpty) speaker = _decodeEntities(name);
      }
      body = _decodeEntities(
        body.replaceAll(_anyTag, '').replaceAll(_styleOverride, ''),
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (body.isEmpty) continue;
      out.add(
        TranscriptSegment(
          start: start,
          end: end < start ? null : end,
          speaker: speaker,
          text: body,
        ),
      );
    }
    return _byStart(out);
  } catch (_) {
    return const [];
  }
}

/// Segments in time order; equal starts keep their order (`sort` is not
/// stable).
List<TranscriptSegment> _byStart(List<TranscriptSegment> segments) {
  final indexed = [for (var i = 0; i < segments.length; i++) (i, segments[i])]
    ..sort((a, b) {
      final c = a.$2.start.compareTo(b.$2.start);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final e in indexed) e.$2];
}

// --- Podcasting 2.0 JSON ---

/// Podcasting 2.0 JSON transcript: `segments` with `startTime`, `endTime`
/// (seconds), `body` and `speaker`. Word-level segments are merged into
/// readable lines: a line goes on while the speaker is the same, the gap is
/// short, the sentence is not over, the line is not long and the pieces are
/// short; segments that are already phrases stay as they are.
List<TranscriptSegment> parseJsonTranscript(String text) {
  try {
    final root = jsonDecode(_stripBom(text));
    final list = root is Map ? root['segments'] : root;
    if (list is! List) return const [];
    final raw = <TranscriptSegment>[];
    for (final item in list) {
      if (item is! Map) continue;
      final start = _seconds(item['startTime']);
      final body = item['body'];
      if (start == null || body is! String || body.trim().isEmpty) continue;
      final end = _seconds(item['endTime']);
      final speaker = item['speaker'];
      raw.add(
        TranscriptSegment(
          start: start,
          end: end == null || end < start ? null : end,
          speaker: speaker is String && speaker.trim().isNotEmpty
              ? speaker.trim()
              : null,
          text: body,
        ),
      );
      if (raw.length >= _maxSegments * 5) break;
    }
    return _mergeWords(_byStart(raw));
  } catch (_) {
    return const [];
  }
}

Duration? _seconds(Object? value) {
  final v = value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value.trim())
      : null;
  if (v == null || !v.isFinite || v < 0 || v > 10000000) return null;
  return Duration(microseconds: (v * 1000000).round());
}

final _sentenceEnd = RegExp('[.!?…。！？]["\'”’)\\]]*\$');
final _endsWithSpace = RegExp(r'\s$');
final _startsWithSpace = RegExp(r'^\s');
final _noSpaceBefore = RegExp(r'^[,.;:!?)\]}%…»”’]');

int _words(String text) =>
    text.trim().isEmpty ? 0 : text.trim().split(RegExp(r'\s+')).length;

List<TranscriptSegment> _mergeWords(List<TranscriptSegment> segments) {
  final out = <TranscriptSegment>[];
  String? text;
  Duration? start;
  Duration? end;
  String? speaker;
  var lastWords = 0;

  void flush() {
    final line = text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (line.isNotEmpty) {
      out.add(
        TranscriptSegment(
          start: start!,
          end: end,
          speaker: speaker,
          text: line,
        ),
      );
    }
    text = null;
  }

  for (final s in segments) {
    final words = _words(s.text);
    final current = text;
    final canJoin =
        current != null &&
        s.speaker == speaker &&
        s.start - (end ?? start!) <= _mergeGap &&
        !_sentenceEnd.hasMatch(current.trimRight()) &&
        current.length < _mergeMaxChars &&
        lastWords <= 4 &&
        words <= 4;
    if (canJoin) {
      final glue =
          _endsWithSpace.hasMatch(current) ||
              _startsWithSpace.hasMatch(s.text) ||
              _noSpaceBefore.hasMatch(s.text)
          ? ''
          : ' ';
      text = '$current$glue${s.text}';
      end = s.end ?? s.start;
    } else {
      flush();
      text = s.text;
      start = s.start;
      end = s.end;
      speaker = s.speaker;
    }
    lastWords = words;
  }
  flush();
  return out.length > _maxSegments ? out.sublist(0, _maxSegments) : out;
}

// --- Static text ---

/// HTML as static text: scripts, styles, comments and tags removed, entities
/// decoded, block elements and `<br>` become line breaks. One segment per
/// paragraph. The HTML itself is never rendered.
List<TranscriptSegment> parseHtmlTranscript(String html) {
  try {
    var t = _stripBom(html)
        .replaceAll(RegExp(r'<!--.*?(-->|$)', dotAll: true), ' ')
        .replaceAll(
          RegExp(
            r'<(script|style|head|template|noscript)\b[^>]*>.*?</\1\s*>',
            caseSensitive: false,
            dotAll: true,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'<(script|style)\b.*$', caseSensitive: false, dotAll: true),
          ' ',
        )
        .replaceAll(RegExp(r'<br\b[^>]*>', caseSensitive: false), '\u0002')
        .replaceAll(
          RegExp(
            r'</?(p|div|h[1-6]|li|ul|ol|table|tr|blockquote|section|article|'
            r'header|footer|pre|hr|dd|dt|dl|figure|figcaption|main|nav|aside)'
            r'\b[^>]*>',
            caseSensitive: false,
          ),
          '\u0001',
        )
        .replaceAll(RegExp(r'<![^>]*>|</?[a-zA-Z][^>]*>'), '');
    t = _decodeEntities(t).replaceAll(RegExp(r'\s+'), ' ');
    final out = <TranscriptSegment>[];
    for (final paragraph in t.split('\u0001')) {
      final lines = [
        for (final line in paragraph.split('\u0002'))
          if (line.trim().isNotEmpty) line.trim(),
      ];
      _addParagraphs(out, lines.join('\n'));
      if (out.length >= _maxSegments) break;
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Plain text as static text: one segment per paragraph (blank-line
/// separated), line breaks inside a paragraph kept.
List<TranscriptSegment> parsePlainTranscript(String text) {
  try {
    final out = <TranscriptSegment>[];
    for (final paragraph in _normalizeNewlines(
      text,
    ).split(RegExp(r'\n\s*\n'))) {
      final lines = [
        for (final line in paragraph.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ];
      _addParagraphs(out, lines.join('\n'));
      if (out.length >= _maxSegments) break;
    }
    return out;
  } catch (_) {
    return const [];
  }
}

void _addParagraphs(List<TranscriptSegment> out, String paragraph) {
  var rest = paragraph;
  while (rest.isNotEmpty) {
    var cut = rest.length;
    if (rest.length > _maxParagraphChars) {
      cut = _maxParagraphChars;
      final window = rest.substring(0, _maxParagraphChars);
      final at = window.lastIndexOf(RegExp(r'[\n ]'));
      if (at > _maxParagraphChars ~/ 2) cut = at;
    }
    final piece = rest.substring(0, cut).trim();
    if (piece.isNotEmpty) {
      out.add(TranscriptSegment(start: Duration.zero, text: piece));
    }
    rest = rest.substring(cut).trimLeft();
  }
}

// --- Entities ---

const _latin1Names =
    'nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy '
    'reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm '
    'raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring '
    'AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde '
    'Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml '
    'Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil '
    'egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve '
    'oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute '
    'thorn yuml';

final Map<String, int> _entities = {
  'amp': 0x26,
  'lt': 0x3C,
  'gt': 0x3E,
  'quot': 0x22,
  'apos': 0x27,
  'hellip': 0x2026,
  'mdash': 0x2014,
  'ndash': 0x2013,
  'lsquo': 0x2018,
  'rsquo': 0x2019,
  'ldquo': 0x201C,
  'rdquo': 0x201D,
  'bull': 0x2022,
  'trade': 0x2122,
  'euro': 0x20AC,
  'lrm': 0x200E,
  'rlm': 0x200F,
  'zwj': 0x200D,
  'zwnj': 0x200C,
  for (final (i, name) in _latin1Names.split(' ').indexed) name: 0xA0 + i,
};

final _entity = RegExp(
  r'&(?:#([xX][0-9a-fA-F]{1,6}|\d{1,7})|([a-zA-Z][a-zA-Z0-9]{1,31}));',
);

/// Decodes character references once; a bad or unknown one is left as it is.
String _decodeEntities(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(_entity, (m) {
    final numeric = m[1];
    final int? code;
    if (numeric != null) {
      code = numeric.startsWith(RegExp('[xX]'))
          ? int.tryParse(numeric.substring(1), radix: 16)
          : int.tryParse(numeric);
    } else {
      code = _entities[m[2]!];
    }
    if (code == null ||
        code < 1 ||
        code > 0x10FFFF ||
        (code >= 0xD800 && code <= 0xDFFF)) {
      return m[0]!;
    }
    return String.fromCharCode(code);
  });
}
