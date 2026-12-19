/// The iVoox audio id carried by a file name (S15 of
/// `odd/tasks/i42-local-audio.md`). Pure Dart.
library;

// iVoox ids are 6 to 9 digits today; fewer than 5 is a number that merely
// follows the word.
final _forms = [
  RegExp(r'ivoox(\d{5,12})', caseSensitive: false),
  RegExp(r'_mf_(\d{5,12})_'),
  RegExp(r'_rf_(\d{5,12})_'),
];

/// The iVoox audio id in [fileName]: the `ivoox<digits>` tail of the name iVoox
/// gives its downloads (`…-ivoox185319262.mp3`), else the `_mf_<digits>_` or
/// `_rf_<digits>_` of its feed and page URLs. Null when the name has none.
String? ivooxAudioId(String fileName) {
  for (final form in _forms) {
    final match = form.firstMatch(fileName);
    if (match != null) return match.group(1);
  }
  return null;
}
