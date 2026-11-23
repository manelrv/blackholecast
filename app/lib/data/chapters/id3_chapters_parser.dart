/// Reads chapters from an ID3v2.3 / ID3v2.4 tag: the `CHAP` and `CTOC` frames
/// of the "ID3v2 Chapter Frame Addendum", with their `TIT2` (title) and `WXXX`
/// (link) sub-frames. Chapter images (`APIC` sub-frames) are not read.
///
/// Written from the public ID3v2.3, ID3v2.4 and chapter addendum
/// specifications. Pure Dart and defensive: whatever the input, the result is
/// a list, never an exception.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../domain/chapter.dart';
import 'json_chapters_parser.dart' show httpUrlOrNull, normalizeChapters;

const _headerLength = 10;
const _maxTitleLength = 300;

/// The bytes the whole ID3v2 tag at the start of [bytes] takes (header, body
/// and footer), read from its 10-byte header; null when [bytes] does not start
/// with a valid ID3v2.3 or ID3v2.4 header. [bytes] may hold only the header.
int? id3TagLength(List<int> bytes) {
  if (bytes.length < _headerLength) return null;
  if (bytes[0] != 0x49 || bytes[1] != 0x44 || bytes[2] != 0x33) return null;
  final major = bytes[3];
  if (major != 3 && major != 4) return null;
  final size = _syncsafe(bytes, 6);
  if (size == null) return null;
  final footer = major == 4 && bytes[5] & 0x10 != 0;
  return _headerLength + size + (footer ? _headerLength : 0);
}

/// The chapters in the ID3v2 tag at the start of [bytes], ordered by start.
///
/// The whole tag must be in [bytes], footer included when the header says
/// there is one (and the footer must repeat the header: `3DI`, version, flags
/// and size); a tag that is cut short gives no chapters. With a top-level
/// `CTOC` frame only the chapters it lists (directly or through nested `CTOC`
/// frames) are returned, in the order of the table when it is flagged
/// ordered, else by start; without one, every `CHAP` by start. Chapters in a
/// table order are not necessarily chronological: use `chapterAt` and the
/// other helpers of `domain/chapter.dart`, which do not assume an order. A tag whose structure does not hold together gives no
/// chapters.
List<Chapter> parseId3Chapters(List<int> bytes) {
  try {
    return _parse(bytes);
  } catch (_) {
    return const [];
  }
}

List<Chapter> _parse(List<int> bytes) {
  final total = id3TagLength(bytes);
  if (total == null) return const [];
  final major = bytes[3];
  final flags = bytes[5];
  final footer = major == 4 && flags & 0x10 != 0;
  final end = total - (footer ? _headerLength : 0);
  if (total > bytes.length) return const [];
  if (footer && !_validFooter(bytes, end)) return const [];

  var body = Uint8List.fromList(bytes.sublist(_headerLength, end));
  // v2.3 unsynchronises the whole tag; v2.4 does it frame by frame.
  if (major == 3 && flags & 0x80 != 0) body = _deunsynchronise(body);

  var offset = 0;
  if (flags & 0x40 != 0) {
    // Extended header: v2.3 size excludes its own 4 bytes, v2.4 includes them.
    final size = major == 3
        ? (body.length >= 4 ? _be32(body, 0) : null)
        : (body.length >= 4 ? _syncsafe(body, 0) : null);
    if (size == null) return const [];
    offset = major == 3 ? 4 + size : size;
    if (offset > body.length) return const [];
  }

  final frames = _readFrames(
    body,
    offset,
    major,
    tagUnsynchronised: major == 4 && flags & 0x80 != 0,
  );
  if (frames == null) return const [];

  final chapters = <String, Chapter>{};
  final order = <String>[];
  final tables = <_Toc>[];
  for (final frame in frames) {
    if (frame.id == 'CHAP') {
      final parsed = _chap(frame.data, major);
      if (parsed != null && !chapters.containsKey(parsed.$1)) {
        chapters[parsed.$1] = parsed.$2;
        order.add(parsed.$1);
      }
    } else if (frame.id == 'CTOC') {
      final toc = _ctoc(frame.data);
      if (toc != null) tables.add(toc);
    }
  }

  final root = tables.where((t) => t.topLevel).firstOrNull;
  var selected = <Chapter>[];
  var ordered = false;
  if (root != null) {
    final byId = {for (final t in tables) t.id: t};
    final visited = <String>{root.id};
    final listed = <String>{};
    void walk(_Toc toc) {
      for (final child in toc.children) {
        final chapter = chapters[child];
        if (chapter != null) {
          if (listed.add(child)) selected.add(chapter);
          continue;
        }
        final nested = byId[child];
        if (nested != null && visited.add(nested.id)) walk(nested);
      }
    }

    walk(root);
    ordered = root.ordered && selected.isNotEmpty;
  }
  if (selected.isEmpty) selected = [for (final id in order) chapters[id]!];
  return normalizeChapters(selected, byStart: !ordered);
}

/// Whether the 10 bytes at [at] are the footer of the tag whose header starts
/// [bytes]: `3DI`, then the header's version, revision, flags and size.
bool _validFooter(List<int> bytes, int at) {
  if (at + _headerLength > bytes.length) return false;
  if (bytes[at] != 0x33 || bytes[at + 1] != 0x44 || bytes[at + 2] != 0x49) {
    return false;
  }
  for (var i = 3; i < _headerLength; i++) {
    if (bytes[at + i] != bytes[i]) return false;
  }
  return true;
}

class _Frame {
  const _Frame(this.id, this.data);

  final String id;
  final Uint8List data;
}

class _Toc {
  const _Toc(this.id, this.topLevel, this.ordered, this.children);

  final String id;
  final bool topLevel;
  final bool ordered;
  final List<String> children;
}

/// The frames in [data] from [offset] to its end; null when the structure is
/// broken (an invalid id or size, a frame that runs past the end). Zero
/// padding ends the list. Compressed and encrypted frames are left out.
List<_Frame>? _readFrames(
  Uint8List data,
  int offset,
  int major, {
  required bool tagUnsynchronised,
}) {
  final frames = <_Frame>[];
  var pos = offset;
  while (pos + _headerLength <= data.length) {
    if (data[pos] == 0) break; // padding
    final id = String.fromCharCodes(data.sublist(pos, pos + 4));
    if (!RegExp(r'^[A-Z0-9]{4}$').hasMatch(id)) return null;
    final size = major == 4 ? _syncsafe(data, pos + 4) : _be32(data, pos + 4);
    if (size == null) return null;
    final start = pos + _headerLength;
    if (start + size > data.length) return null;
    final f2 = data[pos + 9];
    var payload = data.sublist(start, start + size);
    pos = start + size;

    final bool skip;
    var grouped = false;
    var lengthIndicator = false;
    var unsynchronised = tagUnsynchronised;
    if (major == 4) {
      skip = f2 & 0x0c != 0; // compression, encryption
      grouped = f2 & 0x40 != 0;
      lengthIndicator = f2 & 0x01 != 0;
      unsynchronised = unsynchronised || f2 & 0x02 != 0;
    } else {
      skip = f2 & 0xc0 != 0; // compression, encryption
      grouped = f2 & 0x20 != 0;
    }
    if (skip) continue;
    var skipBytes = (grouped ? 1 : 0) + (lengthIndicator ? 4 : 0);
    if (skipBytes > payload.length) continue;
    payload = payload.sublist(skipBytes);
    if (unsynchronised) payload = _deunsynchronise(payload);
    frames.add(_Frame(id, payload));
  }
  return frames;
}

/// (element id, chapter) from the data of a CHAP frame; null when it is too
/// short to hold its fields.
(String, Chapter)? _chap(Uint8List data, int major) {
  final id = _elementId(data);
  if (id == null) return null;
  final fields = id.$2;
  if (fields + 16 > data.length) return null;
  final startMs = _be32(data, fields);
  final endMs = _be32(data, fields + 4);
  var title = '';
  Uri? url;
  final subframes = _readFrames(
    data,
    fields + 16,
    major,
    tagUnsynchronised: false,
  );
  if (subframes != null) {
    String? subtitle;
    var haveTitle = false;
    var haveUrl = false;
    for (final frame in subframes) {
      switch (frame.id) {
        case 'TIT2' when !haveTitle:
          haveTitle = true;
          title = _text(frame.data);
        case 'TIT3' when subtitle == null:
          subtitle = _text(frame.data);
        case 'WXXX' when !haveUrl:
          haveUrl = true;
          url = _link(frame.data);
      }
    }
    if (title.isEmpty && subtitle != null) title = subtitle;
  }
  final start = Duration(milliseconds: startMs);
  final end = Duration(milliseconds: endMs);
  return (
    id.$1,
    Chapter(
      start: start,
      end: endMs != 0xffffffff && end > start ? end : null,
      title: title,
      url: url,
    ),
  );
}

_Toc? _ctoc(Uint8List data) {
  final id = _elementId(data);
  if (id == null) return null;
  var pos = id.$2;
  if (pos + 2 > data.length) return null;
  final flags = data[pos];
  final count = data[pos + 1];
  pos += 2;
  final children = <String>[];
  for (var i = 0; i < count; i++) {
    final child = _elementId(data, pos);
    if (child == null) break;
    children.add(child.$1);
    pos = child.$2;
  }
  return _Toc(id.$1, flags & 0x02 != 0, flags & 0x01 != 0, children);
}

/// The null-terminated ISO-8859-1 element id at [from] and the position after
/// its terminator; null when it has none.
(String, int)? _elementId(Uint8List data, [int from = 0]) {
  for (var i = from; i < data.length; i++) {
    if (data[i] == 0) return (latin1.decode(data.sublist(from, i)), i + 1);
  }
  return null;
}

/// The first string of a text frame's data: an encoding byte, then text.
String _text(Uint8List data) {
  if (data.length < 2) return '';
  final text = _decode(data[0], data.sublist(1));
  final trimmed = text.trim();
  return trimmed.length <= _maxTitleLength
      ? trimmed
      : trimmed.substring(0, _maxTitleLength);
}

/// The link of a WXXX frame: encoding byte, description (terminated in that
/// encoding), then the URL in ISO-8859-1.
Uri? _link(Uint8List data) {
  if (data.length < 2) return null;
  final encoding = data[0];
  final wide = encoding == 1 || encoding == 2;
  var pos = 1;
  while (pos < data.length) {
    if (wide) {
      if (pos + 1 >= data.length) return null;
      if (data[pos] == 0 && data[pos + 1] == 0) {
        pos += 2;
        break;
      }
      pos += 2;
    } else {
      if (data[pos] == 0) {
        pos += 1;
        break;
      }
      pos += 1;
    }
  }
  if (pos > data.length) return null;
  final rest = data.sublist(pos);
  final stop = rest.indexOf(0);
  final raw = latin1.decode(stop < 0 ? rest : rest.sublist(0, stop));
  return httpUrlOrNull(raw);
}

String _decode(int encoding, Uint8List bytes) {
  switch (encoding) {
    case 0:
      final stop = bytes.indexOf(0);
      return latin1.decode(stop < 0 ? bytes : bytes.sublist(0, stop));
    case 3:
      final stop = bytes.indexOf(0);
      return utf8.decode(
        stop < 0 ? bytes : bytes.sublist(0, stop),
        allowMalformed: true,
      );
    case 1 || 2:
      var little = false;
      var from = 0;
      if (bytes.length >= 2) {
        if (bytes[0] == 0xff && bytes[1] == 0xfe) {
          little = true;
          from = 2;
        } else if (bytes[0] == 0xfe && bytes[1] == 0xff) {
          from = 2;
        }
      }
      final units = <int>[];
      for (var i = from; i + 1 < bytes.length; i += 2) {
        final unit = little
            ? bytes[i] | (bytes[i + 1] << 8)
            : (bytes[i] << 8) | bytes[i + 1];
        if (unit == 0) break;
        units.add(unit);
      }
      return String.fromCharCodes(units);
    default:
      return '';
  }
}

/// [data] without the `00` that unsynchronisation put after every `FF`.
Uint8List _deunsynchronise(Uint8List data) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < data.length; i++) {
    out.addByte(data[i]);
    if (data[i] == 0xff && i + 1 < data.length && data[i + 1] == 0) i++;
  }
  return out.takeBytes();
}

int _be32(List<int> b, int at) =>
    (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];

/// A 28-bit synchsafe integer; null when a byte has its high bit set.
int? _syncsafe(List<int> b, int at) {
  if (b.length < at + 4) return null;
  for (var i = 0; i < 4; i++) {
    if (b[at + i] & 0x80 != 0) return null;
  }
  return (b[at] << 21) | (b[at + 1] << 14) | (b[at + 2] << 7) | b[at + 3];
}
