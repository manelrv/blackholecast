/// Lenient parsers for values found in podcast feeds.
library;

final _rfc822 = RegExp(
  r'^(?:[A-Za-z]+,?\s+)?(\d{1,2})\s+([A-Za-z]+)\s+(\d{2}|\d{4})\s+'
  r'(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s+(\S+))?$',
);

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// Offsets in hours of the zone names RFC 822 allows.
const _zoneHours = {
  'z': 0, 'ut': 0, 'utc': 0, 'gmt': 0, //
  'est': -5, 'edt': -4, 'cst': -6, 'cdt': -5,
  'mst': -7, 'mdt': -6, 'pst': -8, 'pdt': -7,
};

final _numericZone = RegExp(r'^([+-])(\d{2}):?(\d{2})$');

/// Parses an RSS date (RFC 822, with common deviations) or an ISO 8601 date.
///
/// Returns the instant in UTC, or null when [input] is not a valid date.
/// A missing or unknown time zone is read as UTC; the day name is ignored.
DateTime? parseFeedDate(String input) {
  final text = input.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return null;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(text)) return _parseIso(text);

  final match = _rfc822.firstMatch(text);
  if (match == null) return null;

  final day = int.parse(match[1]!);
  final monthName = match[2]!.toLowerCase();
  final month = monthName.length >= 3
      ? _months[monthName.substring(0, 3)]
      : null;
  var year = int.parse(match[3]!);
  if (match[3]!.length == 2) year += year < 50 ? 2000 : 1900;
  final hour = int.parse(match[4]!);
  final minute = int.parse(match[5]!);
  final second = int.parse(match[6] ?? '0');
  final offset = _zoneOffset(match[7]);

  if (month == null || offset == null) return null;
  if (hour > 23 || minute > 59 || second > 60) return null;
  final local = DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second.clamp(0, 59),
  );
  if (local.day != day || local.month != month) return null;
  return local.subtract(offset);
}

Duration? _zoneOffset(String? zone) {
  if (zone == null) return Duration.zero;
  final named = _zoneHours[zone.toLowerCase()];
  if (named != null) return Duration(hours: named);
  final match = _numericZone.firstMatch(zone);
  if (match == null) return Duration.zero;
  final sign = match[1] == '-' ? -1 : 1;
  final hours = int.parse(match[2]!);
  final minutes = int.parse(match[3]!);
  if (hours > 23 || minutes > 59) return null;
  return Duration(minutes: sign * (hours * 60 + minutes));
}

DateTime? _parseIso(String text) {
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  if (parsed.isUtc) return parsed;
  // No zone in the text: read the wall-clock time as UTC.
  return DateTime.utc(
    parsed.year,
    parsed.month,
    parsed.day,
    parsed.hour,
    parsed.minute,
    parsed.second,
    parsed.millisecond,
  );
}

final _durationPart = RegExp(r'^\d+$');
final _secondsPart = RegExp(r'^\d+(?:\.\d+)?$');

/// Parses `itunes:duration`: seconds (`3600`, `1234.5`), `MM:SS` or
/// `HH:MM:SS`. Returns null for anything else.
Duration? parseFeedDuration(String input) {
  final parts = input.trim().split(':');
  if (parts.length > 3) return null;
  final seconds = parts.removeLast();
  if (!_secondsPart.hasMatch(seconds)) return null;
  if (!parts.every(_durationPart.hasMatch)) return null;

  var total = 0;
  for (final part in parts) {
    total = total * 60 + int.parse(part);
  }
  final millis = (double.parse(seconds) * 1000).round();
  return Duration(seconds: total * 60, milliseconds: millis);
}
