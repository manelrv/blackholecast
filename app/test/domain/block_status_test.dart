import 'dart:convert';

import 'package:blackholecast/domain/block_status.dart';
import 'package:flutter_test/flutter_test.dart';

/// The trust rules of the block status file (S3 of
/// `odd/tasks/laliga-block-notice.md`).
void main() {
  final now = DateTime.utc(2026, 12, 5, 20, 30);

  String body({
    Object? schema = 1,
    Object? blocked = true,
    Object? isps = const ['Movistar', 'DIGI'],
    Object? checkedAt = '2026-12-05T20:20:00Z',
    Map<String, Object?> extra = const {},
  }) => jsonEncode({
    'schema': ?schema,
    'blocked': ?blocked,
    'isps': ?isps,
    'checkedAt': ?checkedAt,
    ...extra,
  });

  group('parseBlockStatus', () {
    test('a fresh blocked file is trusted, ISP names in order', () {
      final notice = parseBlockStatus(body(), now);
      expect(notice, isNotNull);
      expect(notice!.isps, ['Movistar', 'DIGI']);
    });

    test('unknown fields are ignored; Masmovil reads MásMóvil', () {
      final notice = parseBlockStatus(
        body(
          isps: ['Masmovil', 'Orange'],
          extra: {
            'ips': ['1.2.3.4'],
            'since': null,
            'new': 1,
          },
        ),
        now,
      );
      expect(notice!.isps, ['MásMóvil', 'Orange']);
    });

    test('no ISP list still means blocked, with no names', () {
      expect(parseBlockStatus(body(isps: null), now)!.isps, isEmpty);
      expect(parseBlockStatus(body(isps: <String>[]), now)!.isps, isEmpty);
    });

    test('non-text ISP entries are dropped', () {
      expect(parseBlockStatus(body(isps: ['DIGI', 3, null, '']), now)!.isps, [
        'DIGI',
      ]);
    });

    test('exactly 30 minutes old is still trusted, one second more is not', () {
      expect(
        parseBlockStatus(body(checkedAt: '2026-12-05T20:00:00Z'), now),
        isNotNull,
      );
      expect(
        parseBlockStatus(body(checkedAt: '2026-12-05T19:59:59Z'), now),
        isNull,
      );
    });

    test('blocked false, missing or not a bool is no block', () {
      expect(parseBlockStatus(body(blocked: false), now), isNull);
      expect(parseBlockStatus(body(blocked: null), now), isNull);
      expect(parseBlockStatus(body(blocked: 'true'), now), isNull);
    });

    test('a schema other than 1, or none, is ignored', () {
      expect(parseBlockStatus(body(schema: 2), now), isNull);
      expect(parseBlockStatus(body(schema: null), now), isNull);
      expect(parseBlockStatus(body(schema: '1'), now), isNull);
    });

    test('a missing or unreadable checkedAt is no block', () {
      expect(parseBlockStatus(body(checkedAt: null), now), isNull);
      expect(parseBlockStatus(body(checkedAt: 'yesterday'), now), isNull);
      expect(parseBlockStatus(body(checkedAt: 5), now), isNull);
    });

    test('malformed input is no block', () {
      expect(parseBlockStatus('', now), isNull);
      expect(parseBlockStatus('not json', now), isNull);
      expect(parseBlockStatus('[1]', now), isNull);
      expect(parseBlockStatus('null', now), isNull);
    });
  });

  group('blockInfoUrl', () {
    test('one page per UI language, English otherwise', () {
      expect(blockInfoUrl('en'), 'https://blackholecast.com/blocks/');
      expect(blockInfoUrl('es'), 'https://blackholecast.com/es/bloqueos/');
      expect(blockInfoUrl('ca'), 'https://blackholecast.com/ca/bloquejos/');
      expect(blockInfoUrl('fr'), 'https://blackholecast.com/blocks/');
    });
  });
}
