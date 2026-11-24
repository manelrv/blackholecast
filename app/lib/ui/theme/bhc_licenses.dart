import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// Asset holding the Space Grotesk SIL Open Font License 1.1 text.
const String spaceGroteskLicenseAsset = 'assets/fonts/space_grotesk/OFL.txt';

bool _registered = false;

/// Registers the bundled font's license so it shows on the app's licenses
/// page. Idempotent; the text is read lazily from the bundled asset.
void registerFontLicenses({AssetBundle? bundle}) {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    final text = await (bundle ?? rootBundle).loadString(
      spaceGroteskLicenseAsset,
    );
    yield LicenseEntryWithLineBreaks(['Space Grotesk'], text);
  });
}
