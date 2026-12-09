import 'package:blackholecast/data/network/ivoox_preview_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _audio = Uri.parse('https://www.ivoox.com/a_mf_1_feed_1.mp3');

void main() {
  test('follows redirects and reads the total of a ranged answer', () async {
    final seen = <http.BaseRequest>[];
    final client = MockClient.streaming((request, _) async {
      seen.add(request);
      if (request.url == _audio) {
        return http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': 'https://cdn.example.com/a.mp3'},
        );
      }
      return http.StreamedResponse(
        Stream.value([0]),
        206,
        headers: {'content-range': 'bytes 0-0/10455069'},
      );
    });
    final probe = IvooxPreviewProbe(client: client, userAgent: 'UA/1');

    expect(await probe.servedBytes(_audio), 10455069);
    expect(seen.map((r) => r.url.host), ['www.ivoox.com', 'cdn.example.com']);
    for (final request in seen) {
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.headers['Range'], 'bytes=0-0');
      expect(request.headers['User-Agent'], 'UA/1');
    }
  });

  test('a server that ignores Range answers with its full length', () async {
    final client = MockClient.streaming(
      (_, _) async => http.StreamedResponse(
        Stream.value([0]),
        200,
        contentLength: 73574191,
      ),
    );
    final probe = IvooxPreviewProbe(client: client, userAgent: 'UA/1');
    expect(await probe.servedBytes(_audio), 73574191);
  });

  test('no size on errors, unknown totals or a failed request', () async {
    Future<int?> served(http.Client client) => IvooxPreviewProbe(
      client: client,
      userAgent: 'UA/1',
    ).servedBytes(_audio);

    expect(
      await served(
        MockClient.streaming(
          (_, _) async => http.StreamedResponse(const Stream.empty(), 404),
        ),
      ),
      isNull,
    );
    expect(
      await served(
        MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.value([0]),
            206,
            headers: {'content-range': 'bytes 0-0/*'},
          ),
        ),
      ),
      isNull,
    );
    expect(
      await served(
        MockClient.streaming((_, _) async => throw http.ClientException('x')),
      ),
      isNull,
    );
  });

  test('stops after too many redirects', () async {
    var calls = 0;
    final client = MockClient.streaming((request, _) async {
      calls++;
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': request.url.toString()},
      );
    });
    final probe = IvooxPreviewProbe(client: client, userAgent: 'UA/1');
    expect(await probe.servedBytes(_audio), isNull);
    expect(calls, lessThanOrEqualTo(6));
  });
}
