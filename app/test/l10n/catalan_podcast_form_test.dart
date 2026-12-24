import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// I54: the Catalan UI uses the IEC form "pòdcast" / "pòdcasts", never
/// "podcast" (also inside ICU plural branches and compound phrases).
void main() {
  test('no app_ca.arb value has "podcast" without the accent', () {
    final arb = jsonDecode(
      File('lib/l10n/arb/app_ca.arb').readAsStringSync(),
    ) as Map<String, dynamic>;
    final word = RegExp(r'\bpodcasts?\b', caseSensitive: false);
    // `{podcast}` is a placeholder name, not text.
    final placeholder = RegExp(r'\{\s*\w+\s*\}');
    final offenders = [
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            word.hasMatch((e.value as String).replaceAll(placeholder, '')))
          e.key,
    ];
    expect(offenders, isEmpty);
  });
}
