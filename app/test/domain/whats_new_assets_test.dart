import 'dart:io';

import 'package:blackholecast/domain/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';

/// The bundled notes are read only on a device; a malformed file is skipped
/// silently there (WhatsNewNotes.parse returns null), so check them here.
void main() {
  final files = Directory('assets/whats_new')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList();

  test('every bundled notes file parses, in en, es and ca alike', () {
    expect(files, isNotEmpty);
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(WhatsNewNotes.parse(source), isNotNull, reason: file.path);
      final en = WhatsNewNotes.parse(source)!.linesFor('en');
      for (final lang in ['es', 'ca']) {
        final lines = WhatsNewNotes.parse(source)!.linesFor(lang);
        expect(lines, isNot(same(en)), reason: '${file.path}: no $lang lines');
        expect(lines.length, en.length, reason: '${file.path}: $lang');
      }
    }
  });
}
