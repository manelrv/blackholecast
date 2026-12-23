import 'package:blackholecast/domain/recent_errors.dart';
import 'package:flutter_test/flutter_test.dart';

class _Boxed<T> {}

void main() {
  test('errorKind is the type name without generic arguments', () {
    expect(
      errorKind(const FormatException('http://x.test/secret')),
      'FormatException',
    );
    expect(errorKind(_Boxed<String>()), '_Boxed');
    expect(errorKind('a message'), 'String');
  });

  test('kinds and codes keep only safe characters and a bounded length', () {
    expect(
      sanitizeErrorKind('Bad Kind\nhttp://x.test/a?b=c'),
      'BadKindhttpxtestabc',
    );
    expect(sanitizeErrorKind('???'), 'Unknown');
    expect(sanitizeErrorKind('A' * 100), 'A' * 64);
    expect(sanitizeErrorCode('-1'), '-1');
    expect(sanitizeErrorCode('12 34\n'), '1234');
    expect(sanitizeErrorCode('///'), isNull);
    expect(sanitizeErrorCode(null), isNull);
    expect(sanitizeErrorCode('9' * 40), '9' * 16);
  });
}
