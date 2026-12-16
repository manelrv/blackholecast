import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// Asset holding the Space Grotesk SIL Open Font License 1.1 text.
const String spaceGroteskLicenseAsset = 'assets/fonts/space_grotesk/OFL.txt';

/// Assets holding the SIL Open Font License 1.1 texts of the other bundled
/// theme fonts.
const String jetBrainsMonoLicenseAsset = 'assets/fonts/jetbrains_mono/OFL.txt';
const String chakraPetchLicenseAsset = 'assets/fonts/chakra_petch/OFL.txt';

/// Asset holding the MIT licence of the vendored whisper.cpp and ggml (the
/// on-device transcription engine): Flutter's automatic package licences do
/// not reach a vendored tree, and MIT needs the notice in the binaries.
const String whisperCppLicenseAsset =
    'packages/whisper_engine/third_party/whisper.cpp/LICENSE';

bool _registered = false;

/// Registers the licences of what the app bundles outside pub packages (the
/// bundled fonts, whisper.cpp / ggml, Unicode CLDR) so they show on the app's licences
/// page. Idempotent; the texts are read lazily from the bundled assets.
void registerFontLicenses({AssetBundle? bundle}) {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    final text = await (bundle ?? rootBundle).loadString(
      spaceGroteskLicenseAsset,
    );
    yield LicenseEntryWithLineBreaks(['Space Grotesk'], text);
    for (final (name, asset) in [
      ('JetBrains Mono', jetBrainsMonoLicenseAsset),
      ('Chakra Petch', chakraPetchLicenseAsset),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await (bundle ?? rootBundle).loadString(asset));
    }
    final whisper = await (bundle ?? rootBundle).loadString(
      whisperCppLicenseAsset,
    );
    yield LicenseEntryWithLineBreaks(['whisper.cpp', 'ggml'], whisper);
    yield const LicenseEntryWithLineBreaks(['Unicode CLDR'], cldrLicense);
  });
}

/// Licence of the Unicode CLDR territory names behind the radio country
/// picker (`ui/radio/country_names.dart`); same text as
/// THIRD_PARTY_NOTICES.md at the repository root.
const String cldrLicense = '''
Unicode CLDR 49.0.0 territory names (en, es, ca), under the Unicode License v3.

Copyright © 1991-2026 Unicode, Inc. Data distributed under the Unicode License v3 (https://www.unicode.org/license.txt). Unicode and the Unicode Logo are registered trademarks of Unicode, Inc. in the United States and other countries.

Permission is hereby granted, free of charge, to any person obtaining a copy of data files and any associated documentation (the "Data Files") or software and any associated documentation (the "Software") to deal in the Data Files or Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, and/or sell copies of the Data Files or Software, and to permit persons to whom the Data Files or Software are furnished to do so, provided that either (a) this copyright and permission notice appear with all copies of the Data Files or Software, or (b) this copyright and permission notice appear in associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF THIRD PARTY RIGHTS. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES, OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall not be used in advertising or otherwise to promote the sale, use or other dealings in these Data Files or Software without prior written authorization of the copyright holder.
''';
