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

  for (final name in ['JetBrains Mono', 'Chakra Petch']) {
    test('$name OFL license is registered with the bundled text', () async {
      registerFontLicenses();
      final entries = await LicenseRegistry.licenses
          .where((e) => e.packages.contains(name))
          .toList();
      expect(entries, hasLength(1));
      final text = entries.single.paragraphs.map((p) => p.text).join('\n');
      expect(text, contains('SIL Open Font License'));
      expect(text, contains(name.replaceAll(' ', ' ')));
    });
  }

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

  test('the Unicode CLDR licence of the country names is registered', () async {
    registerFontLicenses();
    final entries = await LicenseRegistry.licenses
        .where((e) => e.packages.contains('Unicode CLDR'))
        .toList();
    expect(entries, hasLength(1));
    final text = entries.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('Unicode License v3'));
    expect(text, contains('Permission is hereby granted, free of charge'));
  });
}
