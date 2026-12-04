import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/network/windows_tls.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real Windows check against certificates built for it. Runs only on
/// Windows, with `BHC_WINDOWS_TLS_FIXTURES` naming a folder of DER files made
/// for the host `tls-fixture.test` whose test root (and the intermediates the
/// chains need) the machine trusts for the duration of the run:
///
/// - `valid.der`: root, intermediate, leaf with server auth for the host;
/// - `client-auth-only.der`: the leaf's own EKU is client auth only;
/// - `intermediate-excludes-server-auth.der`: the leaf asks for server auth,
///   but its intermediate is limited to client auth;
/// - `name-constrained.der`: the intermediate excludes the host by name;
/// - `expired.der`, `self-signed.der`;
/// - `untrusted-root.der`: the chain ends in a root nobody installed.
///
/// The folder and the stores are the runner's to create and to clean up (see
/// `docs/architecture.md`, TLS roots on a fresh Windows).
void main() {
  const host = 'tls-fixture.test';
  final dir = Platform.environment['BHC_WINDOWS_TLS_FIXTURES'];
  final skip = !Platform.isWindows
      ? 'Windows only'
      : dir == null
      ? 'BHC_WINDOWS_TLS_FIXTURES is not set'
      : null;

  Uint8List der(String name) => File('$dir/$name.der').readAsBytesSync();

  test('a valid chain for the host is accepted', () {
    expect(windowsTrustsServerCertificate(der('valid'), host), isTrue);
  }, skip: skip);

  test('the same certificate for another host is refused', () {
    expect(windowsTrustsServerCertificate(der('valid'), 'other.test'), isFalse);
  }, skip: skip);

  for (final name in [
    'client-auth-only',
    'intermediate-excludes-server-auth',
    'name-constrained',
    'expired',
    'self-signed',
    'untrusted-root',
  ]) {
    test('$name is refused', () {
      expect(windowsTrustsServerCertificate(der(name), host), isFalse);
      expect(windowsCertificateError(der(name), host), isNonZero);
    }, skip: skip);
  }

  test('garbage and empty input are refused', () {
    expect(
      windowsTrustsServerCertificate(Uint8List.fromList([1, 2, 3]), host),
      isFalse,
    );
    expect(windowsTrustsServerCertificate(Uint8List(0), host), isFalse);
  }, skip: skip);
}
