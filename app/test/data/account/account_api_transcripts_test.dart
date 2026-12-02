import 'dart:typed_data';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

/// `PUT` and `GET /v1/transcripts/{id}` over [AccountApi] (D35): the request
/// as it goes out (bearer, app token, raw gzip body, `X-Sha256`, no
/// redirects) and every answer mapped to a [SyncFailureKind].
void main() {
  final id = 'ab' * 32;
  final sha = 'cd' * 32;

  AccountApi api(Future<http.Response> Function(http.Request) handler) =>
      AccountApi(
        baseUrl: Uri.parse('https://10.0.0.2:8080'),
        client: MockClient(handler),
        userAgent: 'BlackholeCast/test',
        appToken: 'fake-app-token',
      );

  Future<SyncFailureKind> kindOf(Future<Object?> Function() call) async {
    try {
      await call();
    } on SyncException catch (e) {
      return e.kind;
    }
    throw StateError('expected SyncException');
  }

  test('PUT sends the raw gzip body with the hash, the bearer and the app '
      'token', () async {
    late http.Request seen;
    final client = api((request) async {
      seen = request;
      return http.Response('', 201);
    });
    await client.putTranscript('tok', id, sha, Uint8List.fromList([1, 2, 3]));
    expect(seen.method, 'PUT');
    expect(seen.url.toString(), 'https://10.0.0.2:8080/v1/transcripts/$id');
    expect(seen.bodyBytes, [1, 2, 3]);
    expect(seen.headers['Content-Type'], 'application/octet-stream');
    expect(seen.headers['X-Sha256'], sha);
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(seen.headers['X-App-Token'], 'fake-app-token');
    expect(seen.followRedirects, isFalse);
  });

  test('PUT: 204 (replaced) is a success too', () async {
    await api((_) async => http.Response('', 204))
        .putTranscript('tok', id, sha, Uint8List(1));
  });

  test('PUT answers map to fixed kinds', () async {
    Future<SyncFailureKind> put(http.Response response) => kindOf(
      () =>
          api((_) async => response)
              .putTranscript('tok', id, sha, Uint8List(1)),
    );
    expect(
      await put(errorResponse(413, 'quota_exceeded')),
      SyncFailureKind.quotaExceeded,
    );
    expect(
      await put(errorResponse(413, 'payload_too_large')),
      SyncFailureKind.payloadTooLarge,
    );
    expect(
      await put(errorResponse(400, 'invalid_request')),
      SyncFailureKind.invalidRequest,
    );
    expect(
      await put(errorResponse(401, 'unauthorized')),
      SyncFailureKind.unauthorized,
    );
    expect(
      await put(errorResponse(503, 'transcripts_unavailable')),
      SyncFailureKind.unavailable,
    );
    expect(
      await put(errorResponse(500, 'internal_error')),
      SyncFailureKind.server,
    );
    expect(
      await put(
        errorResponse(429, 'rate_limited', headers: {'retry-after': '7'}),
      ),
      SyncFailureKind.rateLimited,
    );
    expect(await put(http.Response('', 418)), SyncFailureKind.unknown);
  });

  test('a network failure is a network kind', () async {
    expect(
      await kindOf(
        () =>
            api((_) async => throw http.ClientException('down'))
                .putTranscript('tok', id, sha, Uint8List(1)),
      ),
      SyncFailureKind.network,
    );
  });

  test('GET returns the stored bytes and the announced hash', () async {
    late http.Request seen;
    final client = api((request) async {
      seen = request;
      return http.Response.bytes([9, 8, 7], 200, headers: {'x-sha256': sha});
    });
    final blob = await client.getTranscript('tok', id);
    expect(seen.method, 'GET');
    expect(seen.url.path, '/v1/transcripts/$id');
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(blob.gzipped, [9, 8, 7]);
    expect(blob.sha256, sha);
  });

  test('GET: 404 is not found, 401 is unauthorized, the app-token 401 is '
      'a server problem', () async {
    Future<SyncFailureKind> get(http.Response response) =>
        kindOf(() => api((_) async => response).getTranscript('tok', id));
    expect(
      await get(errorResponse(404, 'not_found')),
      SyncFailureKind.notFound,
    );
    expect(
      await get(errorResponse(401, 'unauthorized')),
      SyncFailureKind.unauthorized,
    );
    expect(
      await get(
        jsonResponse(401, {
          'error': {
            'code': 'unauthorized',
            'message': AccountApi.appTokenRefusedMessage,
          },
        }),
      ),
      SyncFailureKind.server,
    );
  });
}
