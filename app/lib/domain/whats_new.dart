import 'dart:convert';

/// What to do at start-up with the what's-new of the running build.
enum WhatsNewDecision {
  /// Show the notes, then record the build.
  show,

  /// Record the build without showing anything.
  record,

  /// Leave everything as it is.
  nothing,
}

/// The rule (S2 of `odd/tasks/announcements.md`): every new build with notes
/// shows them once, not only a version change. No recorded build is either a
/// first install (the build is recorded, nothing shows) or an [existingInstall]
/// that updated to the first build with this feature (it is told like any
/// update). The same build or an older one (downgrade) does nothing; a newer
/// one without notes is recorded silently.
WhatsNewDecision decideWhatsNew({
  required int? lastBuild,
  required int build,
  required bool hasNotes,
  required bool existingInstall,
}) {
  if (lastBuild == null && !existingInstall) return WhatsNewDecision.record;
  if (lastBuild != null && build <= lastBuild) return WhatsNewDecision.nothing;
  return hasNotes ? WhatsNewDecision.show : WhatsNewDecision.record;
}

/// The bundled release notes of one build: short lines per language
/// (`app/assets/whats_new/<build>.json`, `{"en": [...], "es": [...],
/// "ca": [...]}`). English is required; any other language is optional.
class WhatsNewNotes {
  const WhatsNewNotes._(this._lines);

  final Map<String, List<String>> _lines;

  /// Reads the file's text; null when it is not JSON, not an object of string
  /// lists, or has no English lines (a malformed file never shows in part).
  static WhatsNewNotes? parse(String source) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?>) return null;
    final lines = <String, List<String>>{};
    for (final entry in json.entries) {
      final value = entry.value;
      if (value is! List || value.any((l) => l is! String)) return null;
      lines[entry.key] = [for (final l in value) (l as String).trim()]
        ..removeWhere((l) => l.isEmpty);
    }
    if (lines['en']?.isNotEmpty != true) return null;
    return WhatsNewNotes._(lines);
  }

  /// The lines for a language code (`es`); English when there are none.
  List<String> linesFor(String languageCode) {
    final own = _lines[languageCode];
    return own != null && own.isNotEmpty ? own : _lines['en']!;
  }
}
