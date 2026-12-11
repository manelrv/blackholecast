/// Whether [title] already states the season/episode label a row would show,
/// so the label line can be hidden. Conservative: only clear matches count,
/// whole numbers only (E12 is not E120 nor E1), leading zeros allowed,
/// case-insensitive.
///
/// The label shown is [numberDisplay] when present; else season and number;
/// else the number alone; else the season alone. The title must state
/// exactly that information:
/// - [numberDisplay]: contains it verbatim as a whole token.
/// - season and number: `T13E12`, `S13E12`, `T13 E12`, `S13.E12`, `13x12`.
/// - number only: leads with the number (optionally after `#`, `Ep`,
///   `Episodio`, `Episode`, `Capítulo`, `Cap.`, `Chapter`) or has one of
///   those keywords followed by the number anywhere.
/// - season only: `T3`, `S3`, `Temporada 3` or `Season 3` as a whole token.
bool titleStatesEpisodeLabel(
  String title, {
  String? numberDisplay,
  int? season,
  double? number,
}) {
  final display = numberDisplay?.trim();
  if (display != null && display.isNotEmpty) {
    return _matches('$_before${RegExp.escape(display)}$_after', title);
  }
  final n = _whole(number);
  if (number != null && n == null) return false;
  if (season != null && n != null) {
    return _matches(
      '$_before(?:[ts]0*$season$_sep[e]0*$n|0*${season}x0*$n)$_after',
      title,
    );
  }
  if (n != null) {
    return _matches(
          '^\\s*(?:#|$_keywords)?\\s*#?0*$n$_after(?![.,]\\d)',
          title,
        ) ||
        _matches('$_before(?:$_keywords)\\s*#?0*$n$_after(?![.,]\\d)', title);
  }
  if (season != null) {
    return _matches(
      '$_before(?:[ts]|temporada\\s+|season\\s+)0*$season$_after',
      title,
    );
  }
  return false;
}

const _before = r'(?<![\p{L}\p{N}])';
const _after = r'(?![\p{L}\p{N}])';
const _sep = r'[\s.\-]*';
const _keywords = r'ep\.?|episodio|episode|capítulo|cap\.?|chapter';

int? _whole(double? number) =>
    number != null && number >= 0 && number == number.truncateToDouble()
    ? number.toInt()
    : null;

bool _matches(String pattern, String title) =>
    RegExp(pattern, caseSensitive: false, unicode: true).hasMatch(title);
