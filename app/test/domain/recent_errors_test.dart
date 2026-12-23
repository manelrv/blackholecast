import 'package:blackholecast/data/errors/error_kind.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class BearerAbc123HttpsXTestSecret implements Exception {
  @override
  String toString() => 'https://x.test/a?token=abc';
}

class _SecretError extends Error {}

void main() {
  test('an exception cannot supply the stored kind text', () {
    expect(errorKind(BearerAbc123HttpsXTestSecret()), 'Exception');
    expect(errorKind(_SecretError()), 'Error');
    expect(errorKind('https://x.test/a'), 'Other');
    expect(errorKind(42), 'Other');
  });

  test('known types map to fixed names', () {
    expect(errorKind(const FormatException('x')), 'FormatException');
    expect(errorKind(StateError('x')), 'StateError');
    expect(errorKind(ArgumentError('x')), 'ArgumentError');
    expect(errorKind(RangeError('x')), 'RangeError');
    expect(errorKind(UnimplementedError('x')), 'UnimplementedError');
    expect(errorKind(UnsupportedError('x')), 'UnsupportedError');
    expect(errorKind(PlatformException(code: 'x')), 'PlatformException');
    expect(errorKind(MissingPluginException()), 'MissingPluginException');
    expect(errorKind(PlayerException(1, 'm', 0)), 'PlayerException');
  });

  test('codes come from typed fields only', () {
    expect(errorKindAndCode(PlayerException(-1, 'http://x', 0)).code, '-1');
    expect(errorKindAndCode(PlatformException(code: 'ERR_1')).code, 'ERR_1');
    expect(
      errorKindAndCode(PlatformException(code: 'http://x.test/a')).code,
      isNull,
    );
    expect(errorKindAndCode(PlatformException(code: 'A' * 17)).code, isNull);
    expect(errorKindAndCode(StateError('12')).code, isNull);
  });
}
