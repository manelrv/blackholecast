import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// I54: the Catalan UI uses the IEC form "pòdcast" / "pòdcasts", never
/// "podcast" (also inside ICU plural branches and compound phrases).
final _word = RegExp(r'\bpodcasts?\b', caseSensitive: false);
final _argument = RegExp(r'^\s*\w+\s*$');
final _icu = RegExp(r'^\s*\w+\s*,\s*(plural|select|selectordinal)\s*,');
final _branch = RegExp(r'\s*(=\d+|\w+)\s*\{');

/// The index of the `}` closing the `{` at [open].
int _close(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    if (s[i] == '{') depth++;
    if (s[i] == '}' && --depth == 0) return i;
  }
  return s.length - 1;
}

/// The text a user reads in ICU [message]: argument names (`{podcast}`,
/// `{count, plural, ...}`) are dropped, branch bodies (`one{...}`) are kept.
String _visibleText(String message) {
  final out = StringBuffer();
  var i = 0;
  while (i < message.length) {
    if (message[i] != '{') {
      out.write(message[i++]);
      continue;
    }
    final end = _close(message, i);
    final inner = message.substring(i + 1, end);
    final header = _icu.firstMatch(inner);
    if (header != null) {
      var rest = inner.substring(header.end);
      for (var m = _branch.matchAsPrefix(rest); m != null;) {
        final open = m.end - 1;
        final close = _close(rest, open);
        out.write(' ${_visibleText(rest.substring(open + 1, close))} ');
        rest = rest.substring(close + 1);
        m = _branch.matchAsPrefix(rest);
      }
    } else if (!_argument.hasMatch(inner)) {
      out.write(inner);
    }
    i = end + 1;
  }
  return out.toString();
}

/// Whether [message] has the word podcast(s) without the accent in its text
/// (a placeholder named `podcast` is not text).
bool hasUnaccentedPodcast(String message) =>
    _word.hasMatch(_visibleText(message));

void main() {
  test('no Catalan What\'s New entry has "podcast" without the accent', () {
    final offenders = <String>[];
    for (final f in Directory(
      'assets/whats_new',
    ).listSync().whereType<File>()) {
      final json = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      for (final line in (json['ca'] as List? ?? const [])) {
        if (hasUnaccentedPodcast(line as String)) {
          offenders.add('${f.uri.pathSegments.last}: $line');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('no app_ca.arb value has "podcast" without the accent', () {
    final arb = jsonDecode(
      File('lib/l10n/arb/app_ca.arb').readAsStringSync(),
    ) as Map<String, dynamic>;
    final offenders = [
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            hasUnaccentedPodcast(e.value as String))
          e.key,
    ];
    expect(offenders, isEmpty);
  });

  test('rejects a one-word ICU branch but allows a podcast placeholder', () {
    expect(hasUnaccentedPodcast('Podcast desconegut'), isTrue);
    expect(
      hasUnaccentedPodcast('{count, plural, =1{Podcast} other{Pòdcasts}}'),
      isTrue,
    );
    expect(hasUnaccentedPodcast('Segueix {podcast}'), isFalse);
    expect(
      hasUnaccentedPodcast('{count, plural, =1{1 pòdcast} other{{count} x}}'),
      isFalse,
    );
  });
}
