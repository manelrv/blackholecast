/// Finds the times a show notes text refers to ("12:34", "1:02:03").
library;

/// One time found in a text: `text.substring(start, end)` is the written time.
class TimestampMatch {
  const TimestampMatch(this.start, this.end, this.time);

  final int start;
  final int end;
  final Duration time;

  @override
  bool operator ==(Object other) =>
      other is TimestampMatch &&
      other.start == start &&
      other.end == end &&
      other.time == time;

  @override
  int get hashCode => Object.hash(start, end, time);

  @override
  String toString() => 'TimestampMatch($start, $end, $time)';
}

// h:mm:ss (minutes always two digits) or m:ss, one or two digits before the
// first colon. Not preceded by a digit, a colon, a slash, a plus or a T (the
// time of an ISO date-time); an m:ss right after h:mm:ss and a sign is a
// "-05:00" / "+01:00" offset, not a time;
// not followed by a digit or a colon (so 12:34:56:78 is nothing); and not part of a date or ratio written with a slash (12:30/2024)
// or of an ISO date-time ("12:34:56Z", "12:34:56+01:00", "12:34:56-05:00",
// "12:34:56.789"). A "-" and another time is a range (7:00-8:15,
// 1:00:00-2:00:00): an offset is a sign and exactly hh:mm.
final _timestamp = RegExp(
  r'(?<![\d:/T+])(?:'
  r'(\d{1,2}):(\d{2}):(\d{2})(?![\d:Z]|/\d|\.\d|[+-]\d{2}:\d{2}(?!:?\d))'
  r'|(?<!\d:\d\d:\d\d[+-])(\d{1,2}):(\d{2})(?![\d:Z+]|/\d|\.\d)'
  r')',
);

/// The times in [text], in order: `h:mm:ss`, `hh:mm:ss`, `m:ss` and `mm:ss`,
/// seconds 00–59 and, with hours, minutes 00–59. With [within] (the episode
/// length, when known) a time beyond it is left out.
List<TimestampMatch> findTimestamps(String text, {Duration? within}) {
  final found = <TimestampMatch>[];
  for (final m in _timestamp.allMatches(text)) {
    final withHours = m.group(1) != null;
    final hours = withHours ? int.parse(m.group(1)!) : null;
    final minutes = int.parse(m.group(withHours ? 2 : 4)!);
    final seconds = int.parse(m.group(withHours ? 3 : 5)!);
    if (seconds > 59) continue;
    if (hours != null && minutes > 59) continue;
    final time = Duration(
      hours: hours ?? 0,
      minutes: minutes,
      seconds: seconds,
    );
    if (within != null && time > within) continue;
    found.add(TimestampMatch(m.start, m.end, time));
  }
  return found;
}
