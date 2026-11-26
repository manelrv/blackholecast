import 'dart:convert';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/feed_submission.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  test(
    'POST /v1/podcasts/submit with bearer, app token and feed_url',
    () async {
      late http.Request seen;
      final h = Harness(
        MockClient((r) async {
          seen = r;
          return jsonResponse(200, {'status': 'submitted'});
        }),
      );
      final result = await h.api.submitPodcast(
        'acc',
        'https://a.example/f.xml',
      );
      expect(result, SubmitResult.submitted);
      expect(seen.method, 'POST');
      expect(seen.url.path, '/v1/podcasts/submit');
      expect(seen.headers['Authorization'], 'Bearer acc');
      expect(seen.headers['X-App-Token'], 'fake-app-token');
      expect(jsonDecode(seen.body), {'feed_url': 'https://a.example/f.xml'});
    },
  );

  test('known', () async {
    final h = Harness(
      MockClient((_) async => jsonResponse(200, {'status': 'known'})),
    );
    expect(
      await h.api.submitPodcast('a', 'https://a.example/f'),
      SubmitResult.known,
    );
  });

  test(
    '503 submission_unavailable, 429 and garbage are AccountExceptions',
    () async {
      for (final response in [
        errorResponse(503, 'submission_unavailable'),
        errorResponse(429, 'rate_limited', headers: {'retry-after': '5'}),
        jsonResponse(200, {'status': 'nope'}),
        http.Response('not json', 200),
        errorResponse(400, 'invalid_request'),
      ]) {
        final h = Harness(MockClient((_) async => response));
        await expectLater(
          h.api.submitPodcast('a', 'https://a.example/f'),
          throwsA(isA<AccountException>()),
        );
      }
    },
  );
}
