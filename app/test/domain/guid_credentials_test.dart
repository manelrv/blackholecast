import 'package:blackholecast/domain/guid_credentials.dart';
import 'package:flutter_test/flutter_test.dart';

/// S8 of `odd/tasks/build-22.md`: one predicate says which episode
/// identifiers embed credentials; sync and sharing both use it.
void main() {
  test('an http(s) URL with userinfo in the authority is credentials', () {
    for (final guid in [
      'https://user:pass@cdn.example.com/ep1.mp3',
      'http://user:pass@cdn.example.com/ep1.mp3',
      'https://token@cdn.example.com/ep1.mp3',
      'HTTPS://user:pass@cdn.example.com/ep1.mp3',
      'https://user:@cdn.example.com/ep1.mp3',
      'https://:pass@cdn.example.com:8443/ep1.mp3',
    ]) {
      expect(guidHasUserInfo(guid), isTrue, reason: guid);
    }
  });

  test('anything else is not', () {
    for (final guid in [
      'https://cdn.example.com/ep1.mp3',
      'https://cdn.example.com/a@b.mp3',
      'https://cdn.example.com/?email=a@b.com',
      'https://cdn.example.com/#a@b',
      'ftp://user:pass@cdn.example.com/ep1.mp3',
      'user@example.com',
      'urn:uuid:5f2c-9a@x',
      'abc-123',
      '',
    ]) {
      expect(guidHasUserInfo(guid), isFalse, reason: guid);
    }
  });

  // The same table is in `server/internal/httpapi/guid_credentials_test.go`:
  // Dart and Go must agree on every input.
  final long = 'u' * 65536;
  final cases = <String, (String, bool)>{
    'user-token': ('https://token@media.example/e', true),
    'ipv6-port': ('HTTPS://u:p%40x@[2001:db8::1]:8443/e', true),
    'ipv6-clean': ('https://[2001:db8::1]:8443/e', false),
    'encoded-username': ('http://a%40b:pw@media.example:8080/e', true),
    'encoded-delimiter': ('https://a%40media.example/e', false),
    'path-at': ('https://media.example:8080/a@b', false),
    'query-at': ('https://media.example?email=a@b', false),
    'fragment-at': ('https://media.example#id@here', false),
    'lead-space-raw': (' https://u:p@media.example/e', false),
    'authority-space-raw': ('https://u:some password@media.example/e', true),
    'empty-userinfo-raw': ('https://@media.example/e', true),
    'plain-id': ('a@b', false),
    'empty': ('', false),
    'long-auth': ('https://$long@media.example/e', true),
    'long-no-auth': ('https://media.example/$long', false),
    'unicode-non-http': ('http\u017f://u:p@media.example/e', false),
    'unicode-non-https': ('https\u017f://u:p@media.example/e', false),
    'unicode-kelvin': ('ht\u212atp://u:p@media.example/e', false),
  };
  for (final MapEntry(:key, value: (guid, want)) in cases.entries) {
    test('table: $key', () => expect(guidHasUserInfo(guid), want));
  }
}
