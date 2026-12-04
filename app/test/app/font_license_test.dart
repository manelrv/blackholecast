import 'package:blackholecast/ui/theme/bhc_licenses.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Space Grotesk OFL license is registered with the bundled text',
    () async {
      registerFontLicenses();
      registerFontLicenses(); // idempotent
      final entries = await LicenseRegistry.licenses
          .where((e) => e.packages.contains('Space Grotesk'))
          .toList();
      expect(entries, hasLength(1));
      final text = entries.single.paragraphs.map((p) => p.text).join('\n');
      expect(text, contains('SIL OPEN FONT LICENSE Version 1.1'));
    },
  );

  test('the vendored whisper.cpp / ggml MIT licence is registered', () async {
    registerFontLicenses();
    final entries = await LicenseRegistry.licenses
        .where((e) => e.packages.contains('whisper.cpp'))
        .toList();
    expect(entries, hasLength(1));
    expect(entries.single.packages, contains('ggml'));
    final text = entries.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('MIT License'));
  });
}
