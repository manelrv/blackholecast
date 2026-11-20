import 'dart:async';

import 'package:blackholecast/data/search/search_http.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Answers the headers after [headerDelay], then never finishes the body.
class _SlowBodyClient extends http.BaseClient {
  _SlowBodyClient(this.headerDelay);
  final Duration headerDelay;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await Future<void>.delayed(headerDelay);
    return http.StreamedResponse(StreamController<List<int>>().stream, 200);
  }
}

void main() {
  test('one deadline covers headers and body together', () async {
    const timeout = Duration(milliseconds: 200);
    final watch = Stopwatch()..start();
    await expectLater(
      getJson(
        _SlowBodyClient(const Duration(milliseconds: 150)),
        Uri.parse('https://example.com/x'),
        userAgent: 'test',
        timeout: timeout,
      ),
      throwsA(
        isA<SearchException>().having(
          (e) => e.kind,
          'kind',
          SearchErrorKind.timeout,
        ),
      ),
    );
    // Two separate budgets would end near 350 ms.
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 300)));
  });
}
