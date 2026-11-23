import 'dart:convert';
import 'dart:typed_data';

/// Builds synthetic ID3v2.3 / v2.4 tags (and the ID3 chapter frames) for
/// tests. Written from the public ID3v2.3, ID3v2.4 and chapter frame addendum
/// specifications.

List<int> _syncsafe(int n) => [
  (n >> 21) & 0x7f,
  (n >> 14) & 0x7f,
  (n >> 7) & 0x7f,
  n & 0x7f,
];

List<int> _be32(int n) => [
  (n >> 24) & 0xff,
  (n >> 16) & 0xff,
  (n >> 8) & 0xff,
  n & 0xff,
];

/// A frame: id, size (plain in v2.3, syncsafe in v2.4), flags, data.
Uint8List id3Frame(String id, List<int> data, {int major = 3, int flags = 0}) =>
    Uint8List.fromList([
      ...ascii.encode(id),
      ...(major == 4 ? _syncsafe(data.length) : _be32(data.length)),
      (flags >> 8) & 0xff,
      flags & 0xff,
      ...data,
    ]);

/// The payload of a text frame (TIT2...): encoding byte, then the text.
Uint8List id3Text(String text, {int encoding = 3}) {
  final List<int> body;
  switch (encoding) {
    case 0:
      body = latin1.encode(text);
    case 1:
      body = [
        0xff,
        0xfe,
        for (final u in text.codeUnits) ...[u & 0xff, u >> 8],
      ];
    case 2:
      body = [
        for (final u in text.codeUnits) ...[u >> 8, u & 0xff],
      ];
    default:
      body = utf8.encode(text);
  }
  return Uint8List.fromList([encoding, ...body]);
}

/// A CHAP frame (without its header): element id, times in ms, the four
/// unused offsets, then [subframes].
Uint8List chapData(
  String elementId,
  int startMs,
  int endMs, {
  List<List<int>> subframes = const [],
}) => Uint8List.fromList([
  ...ascii.encode(elementId),
  0,
  ..._be32(startMs),
  ..._be32(endMs),
  ..._be32(0xffffffff),
  ..._be32(0xffffffff),
  for (final f in subframes) ...f,
]);

Uint8List chapFrame(
  String elementId,
  int startMs,
  int endMs, {
  String? title,
  String? url,
  int major = 3,
  List<List<int>> extra = const [],
}) => id3Frame(
  'CHAP',
  chapData(
    elementId,
    startMs,
    endMs,
    subframes: [
      if (title != null) id3Frame('TIT2', id3Text(title), major: major),
      if (url != null)
        id3Frame('WXXX', [0, 0, ...latin1.encode(url)], major: major),
      ...extra,
    ],
  ),
  major: major,
);

/// A CTOC frame listing [children] (element ids).
Uint8List ctocFrame(
  String elementId,
  List<String> children, {
  bool topLevel = true,
  bool ordered = true,
  int major = 3,
}) => id3Frame('CTOC', [
  ...ascii.encode(elementId),
  0,
  (topLevel ? 2 : 0) | (ordered ? 1 : 0),
  children.length,
  for (final c in children) ...[...ascii.encode(c), 0],
], major: major);

/// A whole tag: header, [frames], then [padding] zero bytes. [flags] is the
/// header flags byte; [body] replaces the frames when a test needs raw bytes.
Uint8List id3Tag(
  List<List<int>> frames, {
  int major = 3,
  int flags = 0,
  int padding = 0,
  List<int>? body,
  int? declaredSize,
}) {
  final content =
      body ?? [for (final f in frames) ...f, ...List.filled(padding, 0)];
  return Uint8List.fromList([
    ...ascii.encode('ID3'),
    major,
    0,
    flags,
    ..._syncsafe(declaredSize ?? content.length),
    ...content,
  ]);
}

/// [data] with every `FF` followed by `00` (unsynchronisation).
List<int> unsynchronise(List<int> data) => [
  for (final b in data) ...(b == 0xff ? [0xff, 0] : [b]),
];
