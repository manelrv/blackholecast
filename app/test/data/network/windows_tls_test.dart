import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/network/windows_tls.dart';
import 'package:flutter_test/flutter_test.dart';

class _Cert implements X509Certificate {
  _Cert(this.der);

  @override
  final Uint8List der;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  final der = Uint8List.fromList([1, 2, 3]);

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
            return true;
          },
        );
        expect(callback(_Cert(der), 'Cdn.Example.com', 443), isTrue);
        expect(seenDer, der);
        expect(seenHost, 'Cdn.Example.com');
      },
    );

    test('rejects when Windows says the chain is not valid', () {
      final callback = windowsTlsCallback(
        windows: true,
        verify: (_, _) => false,
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
    });

    test('rejects when the Windows call throws', () {
      final callback = windowsTlsCallback(
        windows: true,
        verify: (_, _) => throw StateError('crypt32 missing'),
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
    });

    test('never asks Windows on another platform', () {
      var calls = 0;
      final callback = windowsTlsCallback(
        windows: false,
        verify: (_, _) {
          calls++;
          return true;
        },
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
      expect(calls, 0);
    });

    test('defaults to the running platform (the test host is not Windows)', () {
      var calls = 0;
      final callback = windowsTlsCallback(
        verify: (_, _) {
          calls++;
          return true;
        },
      );
      expect(callback(_Cert(der), 'example.com', 443), isFalse);
      expect(calls, 0);
    });
  });

  test(
    'the Windows check rejects empty input and, off Windows, everything',
    () {
      expect(
        windowsTrustsServerCertificate(Uint8List(0), 'example.com'),
        isFalse,
      );
      expect(windowsTrustsServerCertificate(der, ''), isFalse);
      // No crypt32.dll here: the failure to load it is a rejection.
      expect(windowsTrustsServerCertificate(der, 'example.com'), isFalse);
    },
  );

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
