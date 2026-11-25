import 'package:blackholecast/domain/timestamps.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> times(String text, {Duration? within}) => [
  for (final m in findTimestamps(text, within: within))
    text.substring(m.start, m.end),
];

void main() {
  test('finds m:ss, mm:ss, h:mm:ss and hh:mm:ss with positions', () {
    final text = 'a 0:45 b 12:34 c 1:02:03 d 10:00:01';
    expect(findTimestamps(text), [
      const TimestampMatch(2, 6, Duration(seconds: 45)),
      const TimestampMatch(9, 14, Duration(minutes: 12, seconds: 34)),
      const TimestampMatch(17, 24, Duration(hours: 1, minutes: 2, seconds: 3)),
      const TimestampMatch(27, 35, Duration(hours: 10, seconds: 1)),
    ]);
  });

  test('matches next to punctuation and brackets', () {
    expect(times('(12:34) 1:02:03. [5:09], 7:00-8:15'), [
      '12:34',
      '1:02:03',
      '5:09',
      '7:00',
      '8:15',
    ]);
  });

  test('1:2 and 1:234 are not times', () {
    expect(times('ratio 1:2 and 1:234 and 12:3'), isEmpty);
  });

  test('12:34:56:78 and dates or ratios with a slash are not matched', () {
    expect(times('12:34:56:78'), isEmpty);
    expect(times('on 12:30/2024 and 3/12:30'), isEmpty);
  });

  test('seconds above 59 and minutes above 59 with hours are not times', () {
    expect(times('12:60 1:75:00 1:02:60'), isEmpty);
    expect(times('99:59'), ['99:59']);
  });

  test('a time beyond the episode length is dropped; equal is kept', () {
    const within = Duration(minutes: 30);
    expect(times('10:00 30:00 30:01 1:00:00', within: within), [
      '10:00',
      '30:00',
    ]);
    expect(times('1:00:00'), ['1:00:00']);
  });

  test('with hours the minutes need two digits', () {
    expect(times('Broken 1:2:03; valid 1:02:03'), ['1:02:03']);
  });

  test('a time inside an ISO date-time is not a time', () {
    expect(
      times(
        'Published 2026-11-25T12:34:56Z; at 2026-11-25T12:34:56+01:00; '
        'T12:34; 12:34:56.789; 12:34:56-05:00; chapter 4:07',
      ),
      ['4:07'],
    );
  });

  test('a dash with spaces, or a range, still matches', () {
    expect(times('12:34 - 13:45, 7:00-8:15'), [
      '12:34',
      '13:45',
      '7:00',
      '8:15',
    ]);
  });

  test('h:mm:ss ranges link both ends; a -hh:mm offset is not a time '
      '(native review R3-002)', () {
    expect(findTimestamps('1:00:00-2:00:00').map((m) => m.time), [
      const Duration(hours: 1),
      const Duration(hours: 2),
    ]);
    expect(findTimestamps('at 12:34:56-05:00 UTC'), isEmpty);
    expect(findTimestamps('at 12:34:56+01:00'), isEmpty);
  });
}
