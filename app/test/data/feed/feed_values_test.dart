import 'package:blackholecast/data/feed/feed_values.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseFeedDate', () {
    final cases = <String, DateTime?>{
      // RFC 822 / RFC 2822 as used by RSS 2.0.
      'Wed, 18 Nov 2026 10:30:00 +0000': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 10:30:00 GMT': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 12:30:00 +0200': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 05:30:00 EST': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 03:30:00 PDT': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 10:30:00 Z': DateTime.utc(2026, 11, 18, 10, 30),
      // Lenient forms seen in the wild.
      '18 Nov 2026 10:30:00 +0000': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 10:30 +0000': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 8 Nov 2026 10:30:00 +0000': DateTime.utc(2026, 11, 8, 10, 30),
      'Mon, 18 Nov 2026 10:30:00 +0000': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 November 2026 10:30:00 +0000': DateTime.utc(
        2026,
        11,
        18,
        10,
        30,
      ),
      'Wed, 18 Nov 26 10:30:00 +0000': DateTime.utc(2026, 11, 18, 10, 30),
      'Wed, 18 Nov 2026 10:30:00': DateTime.utc(2026, 11, 18, 10, 30),
      '  Wed,  18 Nov 2026  10:30:00 +0000 ': DateTime.utc(
        2026,
        11,
        18,
        10,
        30,
      ),
      'Wed, 18 Nov 2026 10:30:00 +02:00': DateTime.utc(2026, 11, 18, 8, 30),
      // ISO 8601 fallback.
      '2026-11-18T10:30:00Z': DateTime.utc(2026, 11, 18, 10, 30),
      '2026-11-18T12:30:00+02:00': DateTime.utc(2026, 11, 18, 10, 30),
      // Invalid.
      '': null,
      'yesterday': null,
      'Wed, 32 Nov 2026 10:30:00 +0000': null,
      'Wed, 18 Foo 2026 10:30:00 +0000': null,
      'Wed, 18 Nov 2026 25:30:00 +0000': null,
    };

    cases.forEach((input, expected) {
      test('"$input"', () {
        final result = parseFeedDate(input);
        expect(result, expected);
        if (result != null) expect(result.isUtc, isTrue);
      });
    });
  });

  group('parseFeedDuration', () {
    final cases = <String, Duration?>{
      '3600': const Duration(hours: 1),
      '95': const Duration(seconds: 95),
      '1:35': const Duration(minutes: 1, seconds: 35),
      '61:05': const Duration(minutes: 61, seconds: 5),
      '1:02:03': const Duration(hours: 1, minutes: 2, seconds: 3),
      '01:02:03': const Duration(hours: 1, minutes: 2, seconds: 3),
      '1234.5': const Duration(seconds: 1234, milliseconds: 500),
      '1:02:03.25': const Duration(
        hours: 1,
        minutes: 2,
        seconds: 3,
        milliseconds: 250,
      ),
      ' 300 ': const Duration(minutes: 5),
      '0': Duration.zero,
      '': null,
      'abc': null,
      '-5': null,
      '1:2:3:4': null,
      '1::3': null,
    };

    cases.forEach((input, expected) {
      test('"$input"', () => expect(parseFeedDuration(input), expected));
    });
  });
}
