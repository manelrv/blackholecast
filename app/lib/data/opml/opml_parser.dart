/// OPML reader (S3): subscriptions out of an export from any podcast app.
///
/// Pure Dart. Tolerant of what real exports do (byte order marks, legacy
/// encodings, HTML entities, loose whitespace, `url` instead of `xmlUrl`),
/// strict about what it keeps: http(s) feeds only. Entities declared in a DTD
/// are never expanded (the `xml` package does not do it).
library;

import 'dart:convert';

import 'package:xml/xml.dart';

import '../../domain/opml_feed.dart';
import '../../domain/podcast_repository.dart';

/// Largest file accepted.
const opmlMaxBytes = 20 * 1024 * 1024;

enum OpmlParseErrorKind {
  /// The file is over [opmlMaxBytes].
  tooLarge,

  /// Not XML, or XML without `<opml>` and `<body>`.
  notOpml,
}

class OpmlParseException implements Exception {
  const OpmlParseException(this.kind);

  final OpmlParseErrorKind kind;

  @override
  String toString() => 'OpmlParseException(${kind.name})';
}

/// The podcasts in [bytes], in file order, one per feed (see
/// [normalizeFeedUrl]; the first occurrence wins).
///
/// Throws [OpmlParseException] for oversized or non-OPML input. A valid OPML
/// without feeds returns an empty list.
List<OpmlFeed> parseOpml(List<int> bytes) {
  if (bytes.length > opmlMaxBytes) {
    throw const OpmlParseException(OpmlParseErrorKind.tooLarge);
  }
  final XmlDocument document;
  try {
    document = XmlDocument.parse(_sanitize(_decode(bytes)));
  } on XmlException {
    throw const OpmlParseException(OpmlParseErrorKind.notOpml);
  }
  final root = document.rootElement;
  if (_name(root) != 'opml') {
    throw const OpmlParseException(OpmlParseErrorKind.notOpml);
  }
  final body = root.childElements.where((e) => _name(e) == 'body').firstOrNull;
  if (body == null) {
    throw const OpmlParseException(OpmlParseErrorKind.notOpml);
  }

  final seen = <Uri>{};
  final feeds = <OpmlFeed>[];
  for (final outline in body.descendantElements) {
    if (_name(outline) != 'outline') continue;
    final feedUrl = _httpUrl(_attr(outline, 'xmlUrl') ?? _attr(outline, 'url'));
    if (feedUrl == null || !seen.add(normalizeFeedUrl(feedUrl))) continue;
    final title =
        _title(_attr(outline, 'title')) ??
        _title(_attr(outline, 'text')) ??
        feedUrl.host;
    feeds.add(
      OpmlFeed(
        feedUrl: feedUrl,
        title: title,
        htmlUrl: _httpUrl(_attr(outline, 'htmlUrl')),
      ),
    );
  }
  return feeds;
}

String _name(XmlElement element) => element.name.local.toLowerCase();

String? _attr(XmlElement element, String name) {
  final wanted = name.toLowerCase();
  for (final attribute in element.attributes) {
    if (attribute.name.local.toLowerCase() == wanted) return attribute.value;
  }
  return null;
}

Uri? _httpUrl(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) return null;
  final url = Uri.tryParse(text);
  if (url == null || url.host.isEmpty) return null;
  final scheme = url.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https' ? url : null;
}

/// Title text: entities decoded once more (some apps escape twice), white
/// space collapsed; null when nothing is left.
String? _title(String? value) {
  if (value == null) return null;
  final text = _unescape(value).replaceAll(RegExp(r'[\s\u00A0]+'), ' ').trim();
  return text.isEmpty ? null : text;
}

String _decode(List<int> bytes) {
  if (bytes.length >= 2) {
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) return _utf16(bytes, 2, true);
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) return _utf16(bytes, 2, false);
  }
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  final body = start == 0 ? bytes : bytes.sublist(start);
  final charset = RegExp(
    r'''^\s*<\?xml[^>]*?encoding\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(latin1.decode(body.take(200).toList()))?.group(1);
  final text = switch (charset?.toLowerCase()) {
    'iso-8859-1' ||
    'iso-8859-15' ||
    'latin1' ||
    'windows-1252' ||
    'us-ascii' => latin1.decode(body),
    _ => utf8.decode(body, allowMalformed: true),
  };
  return text.trimLeft();
}

String _utf16(List<int> bytes, int start, bool littleEndian) {
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    units.add(
      littleEndian
          ? bytes[i] | bytes[i + 1] << 8
          : bytes[i] << 8 | bytes[i + 1],
    );
  }
  return String.fromCharCodes(units).trimLeft();
}

final _entity = RegExp(
  r'&(#[0-9]+;|#[xX][0-9a-fA-F]+;|[A-Za-z][A-Za-z0-9]*;)?',
);

const _xmlEntities = {'amp', 'lt', 'gt', 'quot', 'apos'};

/// Common HTML entities that XML does not define.
const _htmlEntities = {
  'nbsp': '\u00A0',
  'copy': '©',
  'reg': '®',
  'hellip': '…',
  'ndash': '–',
  'mdash': '—',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'iexcl': '¡',
  'iquest': '¿',
  'aacute': 'á',
  'eacute': 'é',
  'iacute': 'í',
  'oacute': 'ó',
  'uacute': 'ú',
  'agrave': 'à',
  'egrave': 'è',
  'ograve': 'ò',
  'ntilde': 'ñ',
  'uuml': 'ü',
  'ouml': 'ö',
  'auml': 'ä',
  'ccedil': 'ç',
  'Aacute': 'Á',
  'Eacute': 'É',
  'Iacute': 'Í',
  'Oacute': 'Ó',
  'Uacute': 'Ú',
  'Ntilde': 'Ñ',
};

bool _validCodePoint(int value) =>
    value > 0 &&
    value <= 0x10FFFF &&
    !(value >= 0xD800 && value <= 0xDFFF) &&
    value != 0xFFFE &&
    value != 0xFFFF;

int? _numeric(String reference) {
  final hex = reference.startsWith('#x') || reference.startsWith('#X');
  return int.tryParse(
    reference.substring(hex ? 2 : 1, reference.length - 1),
    radix: hex ? 16 : 10,
  );
}

/// Makes the text parseable: escapes bare `&`, replaces HTML-only entities
/// and drops unknown or invalid ones.
String _sanitize(String text) => text.replaceAllMapped(_entity, (match) {
  final reference = match.group(1);
  if (reference == null) return '&amp;';
  if (reference.startsWith('#')) {
    final value = _numeric(reference);
    return value != null && _validCodePoint(value) ? match.group(0)! : '';
  }
  final name = reference.substring(0, reference.length - 1);
  if (_xmlEntities.contains(name)) return match.group(0)!;
  final replacement = _htmlEntities[name];
  return replacement == null ? '' : _escapeXml(replacement);
});

String _escapeXml(String text) =>
    text.replaceAll('&', '&amp;').replaceAll('<', '&lt;');

/// Decodes the entities left in an already parsed value.
String _unescape(String text) => text.replaceAllMapped(_entity, (match) {
  final reference = match.group(1);
  if (reference == null) return match.group(0)!;
  if (reference.startsWith('#')) {
    final value = _numeric(reference);
    return value != null && _validCodePoint(value)
        ? String.fromCharCode(value)
        : '';
  }
  final name = reference.substring(0, reference.length - 1);
  return switch (name) {
    'amp' => '&',
    'lt' => '<',
    'gt' => '>',
    'quot' => '"',
    'apos' => "'",
    _ => _htmlEntities[name] ?? match.group(0)!,
  };
});
