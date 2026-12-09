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
/// bundled fonts, whisper.cpp / ggml) so they show on the app's licences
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
  });
}
