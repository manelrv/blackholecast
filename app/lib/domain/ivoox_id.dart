/// The iVoox audio id carried by a file name (S15 of
/// `odd/tasks/i42-local-audio.md`). Pure Dart.
library;

// The whole digit run after the marker is the id: a run that is too short or
// too long is no id (never a truncated one). iVoox ids are 6 to 9 digits today.
final _forms = [
  RegExp(r'ivoox(\d+)', caseSensitive: false),
  RegExp(r'_mf_(\d+)_'),
  RegExp(r'_rf_(\d+)_'),
];

/// The iVoox audio id in [fileName]: the `ivoox<digits>` tail of the name iVoox
/// gives its downloads (`…-ivoox185319262.mp3`), else the `_mf_<digits>_` or
/// `_rf_<digits>_` of its feed and page URLs. The digits are the whole run and
/// number 5 to 12; null when the name has none.
String? ivooxAudioId(String fileName) {
  for (final form in _forms) {
    for (final match in form.allMatches(fileName)) {
      final id = match.group(1)!;
      if (id.length >= 5 && id.length <= 12) return id;
    }
  }
  return null;
}
