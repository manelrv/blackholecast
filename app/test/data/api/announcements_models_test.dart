import 'dart:convert';

import 'package:blackholecast/data/api/generated/api.dart';
import 'package:flutter_test/flutter_test.dart';

// Same body as the Go handler test (TestAnnouncementsResponseShape) and the
// example in server/api/openapi.yaml, so a contract change that breaks the
// generated models fails here.
const _body =
    '{"announcements":[{"id":"outage-1","kind":"outage","critical":true,'
    '"title":"Interrupció","body":"Cos en català","link":"https://status.example.com/",'
    '"startsAt":"2026-11-20T11:00:00Z","endsAt":"2026-11-20T13:00:00Z"},'
    '{"id":"maint-2","kind":"maintenance","critical":false,"title":"T","body":"B",'
    '"link":null,"startsAt":"2026-11-20T11:00:00Z","endsAt":"2026-11-20T13:00:00Z"}]}';

Map<String, Object?> _json() => jsonDecode(_body) as Map<String, Object?>;

void main() {
  test('decodes announcements with and without a link', () {
    final response = AnnouncementsResponse.fromJson(_json());

    expect(response.announcements, hasLength(2));
    final first = response.announcements[0];
    expect(first.id, 'outage-1');
    expect(first.kind, 'outage');
    expect(first.critical, isTrue);
    expect(first.title, 'Interrupció');
    expect(first.body, 'Cos en català');
    expect(first.link, 'https://status.example.com/');
    expect(first.startsAt, DateTime.utc(2026, 11, 20, 11));
    expect(first.endsAt, DateTime.utc(2026, 11, 20, 13));
    expect(response.announcements[1].link, isNull);
    expect(response.announcements[1].kind, 'maintenance');
  });

  test('decodes an empty list', () {
    expect(
      AnnouncementsResponse.fromJson({'announcements': <Object?>[]})
          .announcements,
      isEmpty,
    );
  });

  test('ignores fields added by a newer server', () {
    final json = _json();
    (json['announcements']! as List).cast<Map<String, Object?>>()[0]['icon'] =
        'wrench';
    json['page'] = 2;

    expect(
      AnnouncementsResponse.fromJson(json).announcements.first.id,
      'outage-1',
    );
  });

  test('an unknown kind does not discard other announcements', () {
    final json = _json();
    final list = (json['announcements']! as List).cast<Map<String, Object?>>();
    list[0]['kind'] = 'celebration';

    final response = AnnouncementsResponse.fromJson(json);

    expect(response.announcements, hasLength(2));
    expect(response.announcements[0].kind, 'celebration');
    expect(response.announcements[1].kind, 'maintenance');
  });

  test('rejects an announcement missing a required field', () {
    final json = _json();
    (json['announcements']! as List).cast<Map<String, Object?>>()[0].remove(
      'endsAt',
    );

    expect(() => AnnouncementsResponse.fromJson(json), throwsA(anything));
  });
}
