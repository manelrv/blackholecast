/// Turns the HTML a feed puts in a description into plain text for display.
library;

final _breaks = RegExp(
  r'<\s*(br\s*/?|/p|/div|/li|/h[1-6])\s*>',
  caseSensitive: false,
);
final _tags = RegExp(r'<[^>]*>');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);');

const _named = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'hellip': '…',
  'ndash': '–',
  'mdash': '—',
};

/// [html] without tags: block ends and `<br>` become line breaks, common
/// entities are decoded, runs of spaces collapse and blank lines shrink to
/// one. Not a sanitizer: the result is shown as text, never as markup.
String plainTextFromHtml(String html) {
  var text = html.replaceAll(_breaks, '\n').replaceAll(_tags, '');
  text = text.replaceAllMapped(_entity, (m) {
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
  return text
      .replaceAll(RegExp(r'[ \t ]+'), ' ')
      .split('\n')
      .map((l) => l.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
