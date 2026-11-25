/// Turns the HTML a feed puts in a description into plain text for display.
library;

/// Paragraph boundaries: `<p>` and `</p>`, headings, lists, quotes.
final _paragraphs = RegExp(
  r'<\s*/?\s*(p|h[1-6]|[uo]l|blockquote)(\s[^>]*)?/?>',
  caseSensitive: false,
);

/// Line boundaries: `<br>`, the end of a `<div>` or of a list item.
final _lines = RegExp(
  r'<\s*(br(\s[^>]*)?/?|/div|/li)\s*>',
  caseSensitive: false,
);

/// A list item starts; it becomes a bullet once the tags are gone.
final _item = RegExp(r'<\s*li(\s[^>]*)?>', caseSensitive: false);
const _bullet = '\uE000';
final _tags = RegExp(r'<[^>]*>');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z][a-zA-Z0-9]*);');

/// Latin-1 entity names in code point order, from U+00A0 (nbsp) to U+00FF.
const _latin1Names =
    'nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml';

const _symbols = <String, int>{
  'amp': 0x0026,
  'lt': 0x003C,
  'gt': 0x003E,
  'quot': 0x0022,
  'apos': 0x0027,
  'OElig': 0x0152,
  'oelig': 0x0153,
  'Scaron': 0x0160,
  'scaron': 0x0161,
  'Yuml': 0x0178,
  'fnof': 0x0192,
  'circ': 0x02C6,
  'tilde': 0x02DC,
  'ensp': 0x2002,
  'emsp': 0x2003,
  'thinsp': 0x2009,
  'zwnj': 0x200C,
  'zwj': 0x200D,
  'lrm': 0x200E,
  'rlm': 0x200F,
  'ndash': 0x2013,
  'mdash': 0x2014,
  'lsquo': 0x2018,
  'rsquo': 0x2019,
  'sbquo': 0x201A,
  'ldquo': 0x201C,
  'rdquo': 0x201D,
  'bdquo': 0x201E,
  'dagger': 0x2020,
  'Dagger': 0x2021,
  'bull': 0x2022,
  'hellip': 0x2026,
  'permil': 0x2030,
  'prime': 0x2032,
  'Prime': 0x2033,
  'lsaquo': 0x2039,
  'rsaquo': 0x203A,
  'oline': 0x203E,
  'euro': 0x20AC,
  'trade': 0x2122,
  'larr': 0x2190,
  'uarr': 0x2191,
  'rarr': 0x2192,
  'darr': 0x2193,
  'harr': 0x2194,
};

final Map<String, String> _named = {
  for (final (i, name) in _latin1Names.split(' ').indexed)
    name: String.fromCharCode(0xA0 + i),
  for (final e in _symbols.entries) e.key: String.fromCharCode(e.value),
};

/// [text] with its HTML entities decoded: numeric (`&#233;`, `&#xE9;`) and
/// the HTML 4 named set (Latin-1, symbols and typographic marks). Unknown
/// names and invalid numbers stay as written. Decoding happens once:
/// `&amp;aacute;` becomes `&aacute;`.
String decodeHtmlEntities(String text) => text.replaceAllMapped(_entity, (m) {
  final body = m[1]!;
  if (body.startsWith('#')) {
    final hex = body.startsWith('#x');
    final code = int.tryParse(
      body.substring(hex ? 2 : 1),
      radix: hex ? 16 : 10,
    );
    return code == null || code <= 0 || code > 0x10FFFF
        ? m[0]!
        : String.fromCharCode(code);
  }
  return _named[body] ?? m[0]!;
});

/// [html] without tags: paragraphs and headings are separated by a blank
/// line, `<br>`, `<div>` and list items end the line (items start with a
/// bullet), entities are decoded, runs of spaces collapse and blank lines
/// shrink to one. Not a sanitizer: the result is shown as text, never as
/// markup.
String plainTextFromHtml(String html) {
  var text = html
      .replaceAll(_paragraphs, '\n\n')
      .replaceAll(_lines, '\n')
      .replaceAll(_item, _bullet)
      .replaceAll(_tags, '');
  text = decodeHtmlEntities(text);
  return text
      .replaceAll(RegExp(r'[ \t ]+'), ' ')
      .split('\n')
      .map((l) => l.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim()
      .replaceAll(_bullet, '• ');
}
