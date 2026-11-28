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

/// Decodes a transcript file. A UTF-16 byte order mark (`FF FE` little endian,
/// `FE FF` big endian) selects UTF-16 (an odd trailing byte is dropped, an
/// unpaired surrogate becomes U+FFFD); anything else is UTF-8 (invalid bytes
/// replaced), with a UTF-8 BOM (`EF BB BF`) dropped. Without a BOM the file is
/// UTF-8: UTF-16 is not guessed.
String decodeTranscriptText(List<int> bytes) {
  if (bytes.length >= 2) {
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) return _decodeUtf16(bytes, true);
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) return _decodeUtf16(bytes, false);
  }
  return _stripBom(utf8.decode(bytes, allowMalformed: true));
}

String _decodeUtf16(List<int> bytes, bool little) {
  final units = <int>[];
  for (var i = 2; i + 1 < bytes.length; i += 2) {
    units.add(
      little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    );
  }
  final out = <int>[];
  for (var i = 0; i < units.length; i++) {
    final unit = units[i];
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      final next = i + 1 < units.length ? units[i + 1] : 0;
      if (next >= 0xDC00 && next <= 0xDFFF) {
        out
          ..add(unit)
          ..add(next);
        i++;
      } else {
        out.add(0xFFFD);
      }
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      out.add(0xFFFD);
    } else {
      out.add(unit);
    }
  }
  return String.fromCharCodes(out);
}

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
/// `REGION` blocks are ignored, and so is the header, which is only the first
/// block of the file (a later block that starts with `WEBVTT` is a cue).
List<TranscriptSegment> parseWebVtt(String text) =>
    _parseCues(text, voices: true);

/// SubRip: an index line (optional), `hh:mm:ss,mmm --> hh:mm:ss,mmm`, text.
List<TranscriptSegment> parseSrt(String text) =>
    _parseCues(text, voices: false);

final _timestamp = RegExp(r'^(?:(\d{1,5}):)?(\d{1,2}):(\d{2})[.,](\d{1,3})$');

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

bool _isSpace(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0B || unit == 0x0C;

bool _isTimeChar(int unit) =>
    (unit >= 0x30 && unit <= 0x39) ||
    unit == 0x3A ||
    unit == 0x2E ||
    unit == 0x2C;

/// The start and end of a timing line, `start --> end` and then nothing or
/// whitespace (cue settings); null when the line is not one. Each time must be
/// a whole token: `00:00:02,000oops` is not a time. One forward scan.
(Duration, Duration)? _parseTiming(String line) {
  final n = line.length;
  var i = 0;
  while (i < n && _isSpace(line.codeUnitAt(i))) {
    i++;
  }
  final startFrom = i;
  while (i < n && _isTimeChar(line.codeUnitAt(i))) {
    i++;
  }
  final startToken = line.substring(startFrom, i);
  while (i < n && _isSpace(line.codeUnitAt(i))) {
    i++;
  }
  if (!line.startsWith('-->', i)) return null;
  i += 3;
  while (i < n && _isSpace(line.codeUnitAt(i))) {
    i++;
  }
  final endFrom = i;
  while (i < n && _isTimeChar(line.codeUnitAt(i))) {
    i++;
  }
  if (i < n && !_isSpace(line.codeUnitAt(i))) return null;
  final start = _parseTimestamp(startToken);
  final end = _parseTimestamp(line.substring(endFrom, i));
  return start == null || end == null ? null : (start, end);
}

/// Blocks of [text] (lines already separated by `\n`): runs of lines with
/// something other than whitespace, split at blank lines. Forward only: each
/// block is one substring of the source.
Iterable<String> _blocks(String text) sync* {
  final n = text.length;
  var blockStart = -1;
  var blockEnd = 0;
  var lineStart = 0;
  while (lineStart <= n) {
    var lineEnd = text.indexOf('\n', lineStart);
    if (lineEnd < 0) lineEnd = n;
    var blank = true;
    for (var i = lineStart; i < lineEnd; i++) {
      if (!_isSpace(text.codeUnitAt(i))) {
        blank = false;
        break;
      }
    }
    if (blank) {
      if (blockStart >= 0) yield text.substring(blockStart, blockEnd);
      blockStart = -1;
    } else {
      if (blockStart < 0) blockStart = lineStart;
      blockEnd = lineEnd;
    }
    lineStart = lineEnd + 1;
  }
  if (blockStart >= 0) yield text.substring(blockStart, blockEnd);
}

/// Whether [block] is the `WEBVTT` header: it starts with `WEBVTT` and then
/// ends or has a space, tab or line break.
bool _isVttHeader(String block) =>
    block.startsWith('WEBVTT') &&
    (block.length == 6 ||
        _isSpace(block.codeUnitAt(6)) ||
        block.codeUnitAt(6) == 0x0A);

bool _isSkippedBlock(String block) {
  for (final word in const ['NOTE', 'STYLE', 'REGION']) {
    if (block.startsWith(word) &&
        (block.length == word.length ||
            _isSpace(block.codeUnitAt(word.length)) ||
            block.codeUnitAt(word.length) == 0x0A)) {
      return true;
    }
  }
  return false;
}

/// The text of a cue without markup and the speaker of its first voice span.
///
/// One forward pass: a `<` that has a `>` after it starts a tag that is
/// dropped; with [voices] the first `<v Name>` or `<v.class Name>` gives the
/// speaker; `{\...}` style overrides are dropped. Once there is no `>` (or no
/// `}`) left, no later `<` (`{\`) can be closed, so the rest is plain text.
(String, String?) _cueText(String body, {required bool voices}) {
  final out = StringBuffer();
  String? speaker;
  var i = 0;
  var closeTag = true;
  var closeBrace = true;
  // Next `<` / `{\` at or after [i]; -2: not looked for yet, -1: none left.
  var lt = -2;
  var brace = -2;
  while (i < body.length) {
    if (closeTag && lt != -1 && lt < i) lt = body.indexOf('<', i);
    if (closeBrace && brace != -1 && brace < i) {
      brace = body.indexOf('{\\', i);
    }
    final nextTag = closeTag ? lt : -1;
    final nextBrace = closeBrace ? brace : -1;
    final next = nextTag < 0
        ? nextBrace
        : (nextBrace < 0
              ? nextTag
              : (nextTag < nextBrace ? nextTag : nextBrace));
    if (next < 0) {
      out.write(body.substring(i));
      break;
    }
    out.write(body.substring(i, next));
    if (next == nextTag) {
      final gt = body.indexOf('>', next + 1);
      if (gt < 0) {
        // No `>` is left, so no later `<` can start a tag either.
        closeTag = false;
        out.write('<');
        i = next + 1;
        continue;
      }
      if (voices && speaker == null) {
        speaker = _voiceName(body, next + 1, gt);
      }
      i = gt + 1;
    } else {
      final close = body.indexOf('}', next + 2);
      if (close < 0) {
        closeBrace = false;
        out.write('{\\');
        i = next + 2;
        continue;
      }
      i = close + 1;
    }
  }
  return (out.toString(), speaker);
}

/// The voice name of the tag between [from] and [to] (exclusive), or null:
/// `v`, then optional `.class` parts, then whitespace and the name.
String? _voiceName(String body, int from, int to) {
  if (from >= to || body.codeUnitAt(from) != 0x76) return null;
  var i = from + 1;
  while (i < to && body.codeUnitAt(i) == 0x2E) {
    while (i < to && !_isSpace(body.codeUnitAt(i))) {
      i++;
    }
  }
  if (i >= to || !_isSpace(body.codeUnitAt(i))) return null;
  final name = body.substring(i, to).trim();
  return name.isEmpty ? null : _decodeEntities(name);
}

List<TranscriptSegment> _parseCues(String text, {required bool voices}) {
  try {
    final out = <TranscriptSegment>[];
    var first = true;
    for (final block in _blocks(_normalizeNewlines(text))) {
      final isFirst = first;
      first = false;
      if (out.length >= _maxSegments) break;
      if (voices && isFirst && _isVttHeader(block)) continue;
      if (voices && _isSkippedBlock(block)) continue;
      final lines = block.split('\n');
      // The timing line is the first line, or the second after an identifier.
      var at = -1;
      (Duration, Duration)? timing;
      for (var i = 0; i < lines.length && i < 2; i++) {
        timing = _parseTiming(lines[i]);
        if (timing != null) {
          at = i;
          break;
        }
      }
      if (at < 0 || timing == null) continue;
      final (start, end) = timing;
      final (raw, speaker) = _cueText(
        lines.skip(at + 1).join('\n'),
        voices: voices,
      );
      final body = _decodeEntities(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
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

bool _isWhitespaceUnit(int unit) =>
    unit == 0x20 ||
    (unit >= 0x09 && unit <= 0x0D) ||
    unit == 0xA0 ||
    unit == 0x2028 ||
    unit == 0x2029 ||
    unit == 0xFEFF;

/// Whether [text] ends a sentence: its last character that is not whitespace
/// or a closing quote or bracket is `. ! ? …` (or the CJK equivalents).
/// Looks at the end only.
bool _endsSentence(String text) {
  var i = text.length - 1;
  while (i >= 0) {
    final unit = text.codeUnitAt(i);
    if (_isWhitespaceUnit(unit) ||
        unit == 0x22 ||
        unit == 0x27 ||
        unit == 0x29 ||
        unit == 0x5D ||
        unit == 0x201D ||
        unit == 0x2019) {
      i--;
      continue;
    }
    return unit == 0x2E ||
        unit == 0x21 ||
        unit == 0x3F ||
        unit == 0x2026 ||
        unit == 0x3002 ||
        unit == 0xFF01 ||
        unit == 0xFF1F;
  }
  return false;
}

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
        !_endsSentence(current) &&
        current.length < _mergeMaxChars &&
        lastWords <= 4 &&
        words <= 4;
    if (canJoin) {
      final glue =
          _isWhitespaceUnit(current.codeUnitAt(current.length - 1)) ||
              _isWhitespaceUnit(s.text.codeUnitAt(0)) ||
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

const _paragraphMark = '\u0001';
const _lineMark = '\u0002';

const _blockTags = {
  'p',
  'div',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'li',
  'ul',
  'ol',
  'table',
  'tr',
  'blockquote',
  'section',
  'article',
  'header',
  'footer',
  'pre',
  'hr',
  'dd',
  'dt',
  'dl',
  'figure',
  'figcaption',
  'main',
  'nav',
  'aside',
};

/// Elements whose content is not text for the reader and is dropped whole.
const _droppedTags = {'script', 'style', 'title', 'template', 'noscript'};

bool _isAsciiLetter(int unit) =>
    (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A);

/// The index of the first [name] closing tag (`</name` and then whitespace,
/// `/` or `>`, ASCII case ignored) at or after [from]; -1 when there is none.
int _indexOfClosing(String s, String name, int from) {
  var i = from;
  while (true) {
    i = s.indexOf('</', i);
    if (i < 0) return -1;
    final end = i + 2 + name.length;
    if (end <= s.length) {
      var match = true;
      for (var k = 0; k < name.length; k++) {
        var unit = s.codeUnitAt(i + 2 + k);
        if (unit >= 0x41 && unit <= 0x5A) unit += 0x20;
        if (unit != name.codeUnitAt(k)) {
          match = false;
          break;
        }
      }
      if (match &&
          (end == s.length ||
              s.codeUnitAt(end) == 0x3E ||
              s.codeUnitAt(end) == 0x2F ||
              _isWhitespaceUnit(s.codeUnitAt(end)))) {
        return i;
      }
    }
    i += 2;
  }
}

/// The text of [html] with block ends and `<br>` marked, in one forward pass
/// over a small tokenizer: comments, `<!...>` and tags are dropped (a tag ends
/// at the first `>` outside quotes), and the content of [_droppedTags] up to
/// their closing tag. A tag, comment or dropped element that never ends ends
/// the text there. Character references are not decoded here.
String _htmlText(String s) {
  final out = StringBuffer();
  final n = s.length;
  var i = 0;
  while (i < n) {
    final lt = s.indexOf('<', i);
    if (lt < 0) {
      out.write(s.substring(i));
      break;
    }
    out.write(s.substring(i, lt));
    if (lt + 1 >= n) {
      out.write('<');
      break;
    }
    final c = s.codeUnitAt(lt + 1);
    if (s.startsWith('<!--', lt)) {
      final end = s.indexOf('-->', lt + 4);
      if (end < 0) break;
      out.write(' ');
      i = end + 3;
    } else if (c == 0x21 || c == 0x3F) {
      final end = s.indexOf('>', lt + 2);
      if (end < 0) break;
      i = end + 1;
    } else if (_isAsciiLetter(c) ||
        (c == 0x2F && lt + 2 < n && _isAsciiLetter(s.codeUnitAt(lt + 2)))) {
      final closing = c == 0x2F;
      var j = lt + (closing ? 2 : 1);
      final nameStart = j;
      while (j < n) {
        final unit = s.codeUnitAt(j);
        if (_isAsciiLetter(unit) ||
            (unit >= 0x30 && unit <= 0x39) ||
            unit == 0x2D ||
            unit == 0x3A) {
          j++;
        } else {
          break;
        }
      }
      final name = s.substring(nameStart, j).toLowerCase();
      // To the `>` that ends the tag, skipping quoted attribute values.
      var end = -1;
      while (j < n) {
        final unit = s.codeUnitAt(j);
        if (unit == 0x22 || unit == 0x27) {
          final q = s.indexOf(String.fromCharCode(unit), j + 1);
          if (q < 0) {
            j = n;
            break;
          }
          j = q + 1;
        } else if (unit == 0x3E) {
          end = j;
          break;
        } else {
          j++;
        }
      }
      if (end < 0) break;
      i = end + 1;
      if (closing) {
        if (_blockTags.contains(name)) out.write(_paragraphMark);
        continue;
      }
      final selfClosing = s.codeUnitAt(end - 1) == 0x2F;
      if (_droppedTags.contains(name) && !selfClosing) {
        final close = _indexOfClosing(s, name, i);
        if (close < 0) break;
        final gt = s.indexOf('>', close + 2);
        if (gt < 0) break;
        i = gt + 1;
      } else if (name == 'br') {
        out.write(_lineMark);
      } else if (_blockTags.contains(name)) {
        out.write(_paragraphMark);
      }
    } else {
      out.write('<');
      i = lt + 1;
    }
  }
  return out.toString();
}

/// HTML as static text: scripts, styles, comments and tags removed, entities
/// decoded once, block elements and `<br>` become line breaks. One segment per
/// paragraph. The HTML itself is never rendered.
List<TranscriptSegment> parseHtmlTranscript(String html) {
  try {
    final text = _decodeEntities(_htmlText(_stripBom(html)))
        .replaceAll(RegExp(r'\s+'), ' ');
    final out = <TranscriptSegment>[];
    for (final paragraph in text.split(_paragraphMark)) {
      final lines = [
        for (final line in paragraph.split(_lineMark))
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
    for (final paragraph in _blocks(_normalizeNewlines(text))) {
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

/// Adds [paragraph] as segments of at most [_maxParagraphChars], cut at the
/// last line break or space in the second half of the window. Advances an
/// offset; the source is never copied again.
void _addParagraphs(List<TranscriptSegment> out, String paragraph) {
  final n = paragraph.length;
  var pos = 0;
  while (pos < n && out.length < _maxSegments) {
    while (pos < n && _isWhitespaceUnit(paragraph.codeUnitAt(pos))) {
      pos++;
    }
    if (pos >= n) break;
    var cut = n;
    if (n - pos > _maxParagraphChars) {
      cut = pos + _maxParagraphChars;
      for (var k = cut; k > pos + _maxParagraphChars ~/ 2; k--) {
        final unit = paragraph.codeUnitAt(k - 1);
        if (unit == 0x0A || unit == 0x20) {
          cut = k;
          break;
        }
      }
    }
    final piece = paragraph.substring(pos, cut).trim();
    if (piece.isNotEmpty) {
      out.add(TranscriptSegment(start: Duration.zero, text: piece));
    }
    pos = cut;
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
