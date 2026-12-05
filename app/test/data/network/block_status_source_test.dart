import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/network/block_status_source.dart';
import 'package:blackholecast/domain/block_status.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  var wall = DateTime.utc(2026, 12, 5, 20, 30);
  const blockedBody =
      '{"schema":1,"blocked":true,"isps":["DIGI"],'
      '"checkedAt":"2026-12-05T20:25:00Z"}';
  final requests = <http.Request>[];

  HttpBlockStatusSource source(
    Future<http.Response> Function(http.Request) handler,
  ) {
    requests.clear();
    wall = DateTime.utc(2026, 12, 5, 20, 30);
    return HttpBlockStatusSource(
      client: MockClient((request) {
        requests.add(request);
        return handler(request);
      }),
      userAgent: 'BlackholeCast/test',
      now: () => wall,
    );
  }

  test('reads the fixed URL with only the User-Agent (and Accept)', () async {
    final s = source((_) async => http.Response(blockedBody, 200));
    final notice = await s.current();
    expect(notice!.isps, ['DIGI']);
    expect(
      requests.single.url.toString(),
      'https://raw.githubusercontent.com/manelrv/blackholecast/'
      'block-status/status.json',
    );
    expect(requests.single.url.toString(), blockStatusUrl);
    expect(requests.single.headers, {
      'User-Agent': 'BlackholeCast/test',
      'Accept': 'application/json',
    });
  });

  test('404, 500, malformed, stale and network errors are no block', () async {
    final answers = <Future<http.Response> Function()>[
      () async => http.Response('not found', 404),
      () async => http.Response('oops', 500),
      () async => http.Response('{bad', 200),
      () async => http.Response(
        '{"schema":1,"blocked":true,"checkedAt":"2026-12-05T18:00:00Z"}',
        200,
      ),
      () async => throw http.ClientException('down'),
      () async => throw const SocketException('down'),
    ];
    for (final answer in answers) {
      final s = source((_) => answer());
      expect(await s.current(), isNull);
    }
  });

  test('gives up after the timeout', () {
    fakeAsync((async) {
      final s = source((_) => Completer<http.Response>().future);
      var done = false;
      BlockNotice? notice;
      unawaited(
        s.current().then((n) {
          done = true;
          notice = n;
        }),
      );
      async.elapse(const Duration(seconds: 4));
      expect(done, isFalse);
      async.elapse(const Duration(seconds: 2));
      expect(done, isTrue);
      expect(notice, isNull);
    });
  });

  test('at most one fetch per 5 minutes, the answer is cached', () async {
    final s = source((_) async => http.Response(blockedBody, 200));
    expect(await s.current(), isNotNull);
    wall = wall.add(const Duration(minutes: 4, seconds: 59));
    expect(await s.current(), isNotNull);
    expect(requests, hasLength(1));
    wall = wall.add(const Duration(seconds: 1));
    expect(await s.current(), isNotNull);
    expect(requests, hasLength(2));
  });

  test('a failed fetch is cached too: no hammering while it is down', () async {
    final s = source((_) async => http.Response('', 500));
    expect(await s.current(), isNull);
    expect(await s.current(), isNull);
    expect(requests, hasLength(1));
  });

  test('calls at the same time share one fetch', () async {
    final gate = Completer<http.Response>();
    final s = source((_) => gate.future);
    final a = s.current();
    final b = s.current();
    gate.complete(http.Response(blockedBody, 200));
    expect((await a)!.isps, ['DIGI']);
    expect((await b)!.isps, ['DIGI']);
    expect(requests, hasLength(1));
  });
}
