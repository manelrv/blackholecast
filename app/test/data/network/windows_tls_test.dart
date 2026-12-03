import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/network/windows_tls.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';

class _Cert implements X509Certificate {
  _Cert(this.der, {DateTime? until}) : endValidity = until ?? DateTime(2100);

  @override
  final Uint8List der;

  @override
  final DateTime endValidity;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  final der = Uint8List.fromList([1, 2, 3]);
  late List<String> logs;
  setUp(() => logs = []);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('windowsTlsCallback', () {
    test(
      'accepts when Windows says the chain is valid, for the exact host',
      () {
        Uint8List? seenDer;
        String? seenHost;
        final callback = windowsTlsCallback(
          windows: true,
          verify: (d, h) {
            seenDer = d;
            seenHost = h;
            return 0;
          },
          log: logs.add,
        );
        expect(callback(_Cert(der), 'Cdn.Example.com', 443), isTrue);
        expect(seenDer, der);
        expect(seenHost, 'Cdn.Example.com');
        expect(logs, isEmpty);
      },
    );

    test('rejects and logs the host and the Windows error, nothing else', () {
      final callback = windowsTlsCallback(
        windows: true,
        verify: (_, _) => 0x800B010F,
        log: logs.add,
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
      expect(logs, [contains('example.com')]);
      expect(logs.single, contains('0x800b010f'));
      expect(logs.single, isNot(contains('1, 2, 3')));
    });

    test('rejects when the Windows call throws', () {
      final callback = windowsTlsCallback(
        windows: true,
        verify: (_, _) => throw StateError('crypt32 missing'),
        log: logs.add,
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
      expect(
        logs.single,
        allOf(contains('example.com'), contains('StateError')),
      );
      expect(logs.single, isNot(contains('crypt32 missing')));
    });

    test('never asks Windows on another platform', () {
      var calls = 0;
      final callback = windowsTlsCallback(
        windows: false,
        verify: (_, _) {
          calls++;
          return 0;
        },
        log: logs.add,
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
      expect(calls, 0);
      expect(logs, isEmpty);
    });

    test('follows the running platform when none is given', () {
      var calls = 0;
      int verify(Uint8List _, String _) {
        calls++;
        return 0;
      }

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(
        windowsTlsCallback(verify: verify)(_Cert(der), 'example.com', 443),
        isFalse,
      );
      expect(calls, 0);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(
        windowsTlsCallback(verify: verify)(_Cert(der), 'example.com', 443),
        isTrue,
      );
      expect(calls, 1);
    });
  });

  group('the decision is remembered', () {
    var now = DateTime(2026, 12, 3);
    late int calls;
    late int answer;
    late bool Function(X509Certificate, String, int) callback;

    setUp(() {
      now = DateTime(2026, 12, 3);
      calls = 0;
      answer = 0;
      callback = windowsTlsCallback(
        windows: true,
        verify: (_, _) {
          calls++;
          return answer;
        },
        now: () => now,
        log: logs.add,
      );
    });

    test('per host and certificate, for an acceptance and for a refusal', () {
      expect(callback(_Cert(der), 'a.test', 443), isTrue);
      expect(callback(_Cert(der), 'a.test', 443), isTrue);
      expect(calls, 1);

      answer = 5;
      expect(callback(_Cert(der), 'b.test', 443), isFalse);
      expect(callback(_Cert(der), 'b.test', 443), isFalse);
      expect(calls, 2);
      expect(logs, hasLength(1), reason: 'a remembered refusal is not logged');

      // Another host with the same certificate, or another certificate for
      // the same host, is a new question.
      expect(callback(_Cert(der), 'c.test', 443), isFalse);
      expect(callback(_Cert(Uint8List.fromList([9])), 'a.test', 443), isFalse);
      expect(calls, 4);
    });

    test(
      'a refusal is asked again after a minute, an acceptance after an hour',
      () {
        answer = 5;
        expect(callback(_Cert(der), 'a.test', 443), isFalse);
        answer = 0;
        now = now.add(const Duration(seconds: 59));
        expect(callback(_Cert(der), 'a.test', 443), isFalse);
        expect(calls, 1);
        now = now.add(const Duration(seconds: 2));
        expect(callback(_Cert(der), 'a.test', 443), isTrue);
        expect(calls, 2);

        now = now.add(const Duration(minutes: 59));
        expect(callback(_Cert(der), 'a.test', 443), isTrue);
        expect(calls, 2);
        answer = 5;
        now = now.add(const Duration(minutes: 2));
        expect(callback(_Cert(der), 'a.test', 443), isFalse);
        expect(calls, 3);
      },
    );

    test('an acceptance never outlives the certificate', () {
      final cert = _Cert(der, until: now.add(const Duration(minutes: 10)));
      expect(callback(cert, 'a.test', 443), isTrue);
      now = now.add(const Duration(minutes: 9));
      expect(callback(cert, 'a.test', 443), isTrue);
      expect(calls, 1);
      answer = 5; // Windows refuses an expired certificate
      now = now.add(const Duration(minutes: 2));
      expect(callback(cert, 'a.test', 443), isFalse);
      expect(calls, 2);
    });

    test(
      'an acceptance is not remembered for a certificate already past its end',
      () {
        final cert = _Cert(der, until: DateTime(2000));
        expect(callback(cert, 'a.test', 443), isTrue);
        expect(callback(cert, 'a.test', 443), isTrue);
        expect(calls, 2);
      },
    );

    test('keeps a bounded number, the oldest first', () {
      for (var i = 0; i <= verdictCapacity; i++) {
        callback(_Cert(der), 'h$i.test', 443);
      }
      expect(calls, verdictCapacity + 1);
      callback(_Cert(der), 'h$verdictCapacity.test', 443);
      expect(calls, verdictCapacity + 1, reason: 'the newest is kept');
      callback(_Cert(der), 'h0.test', 443);
      expect(calls, verdictCapacity + 2, reason: 'the oldest was dropped');
    });
  });

  test('the Windows check refuses what it cannot check, on any host OS', () {
    expect(windowsCertificateError(Uint8List(0), 'example.com'), isNonZero);
    expect(windowsCertificateError(der, ''), isNonZero);
    // Not a certificate (and, off Windows, no crypt32 at all).
    expect(windowsCertificateError(der, 'example.com'), isNonZero);
    expect(windowsTrustsServerCertificate(der, 'example.com'), isFalse);
  });

  group('installWindowsTlsFallback', () {
    tearDown(() => HttpOverrides.global = null);

    test('does nothing off Windows', () {
      installWindowsTlsFallback(windows: false);
      expect(HttpOverrides.current, isNull);
      expect(isPinnedCallbackClient(HttpClient()), isFalse);
    });

    test('on Windows every client of the isolate is wrapped, once', () {
      var calls = 0;
      installWindowsTlsFallback(
        windows: true,
        callback: (_, _, _) {
          calls++;
          return true;
        },
      );
      final first = HttpOverrides.current;
      expect(first, isA<WindowsTlsOverrides>());
      installWindowsTlsFallback(windows: true);
      expect(HttpOverrides.current, same(first));

      final client = HttpClient();
      addTearDown(client.close);
      expect(isPinnedCallbackClient(client), isTrue);
      // What background_downloader does to its client: it must not stick.
      client.badCertificateCallback = null;
      expect(isPinnedCallbackClient(client), isTrue);
      expect(calls, 0);
    });
  });
}
