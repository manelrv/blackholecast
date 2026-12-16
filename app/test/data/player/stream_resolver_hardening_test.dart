import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/stream_resolver.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_playback_engine.dart';

class DripClient extends http.BaseClient {
  final body = StreamController<List<int>>();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(body.stream, 200);
}

/// Hardening of live radio (T3, S4.6): reconnect budget, ICY titles, system
/// rate commands and playlist reading.
class RedirectedResponse extends http.StreamedResponse
    implements http.BaseResponseWithUrl {
  RedirectedResponse(
    super.stream,
    super.statusCode, {
    super.request,
    required this.url,
  });
  @override
  final Uri url;
}

class Redirected extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      RedirectedResponse(
        Stream.value(utf8.encode('stream.m3u8\n')),
        200,
        request: request,
        url: Uri.parse('https://cdn.test/other/a.m3u'),
      );
}

/// Hardening of live radio (T3, S4.6): reconnect budget, ICY titles, system
/// rate commands and playlist reading.
void main() {
  test(
    'playlist read deadline is not extended by small chunks',
    () => fakeAsync((clock) {
      final client = DripClient();
      final resolver = StreamResolver(createClient: () => client);
      Object? error;
      unawaited(
        resolver
            .resolve('https://radio.test/a.m3u')
            .then<void>(
              (_) {},
              onError: (Object issue) {
                error = issue;
              },
            ),
      );
      clock.flushMicrotasks();
      for (var i = 0; i < 3; i++) {
        clock.elapse(const Duration(seconds: 4));
        client.body.add(utf8.encode('# chunk\n'));
        clock.flushMicrotasks();
      }
      expect(error, isA<TimeoutException>());
    }),
  );

  test(
    'known HLS passes a .m3u manifest to HLS without unwrapping its segment',
    () async {
      const url = 'https://radio.test/live.m3u';
      final engine = FakePlaybackEngine('radio');
      final player = JustAudioEpisodePlayer(
        engine: engine,
        streamResolver: StreamResolver(
          createClient: () => MockClient(
            (_) async => http.Response(
              '#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\nsegment.ts\n',
              200,
            ),
          ),
        ),
      );
      addTearDown(player.dispose);
      await player.playStation(
        const RadioStation(id: 'a', name: 'A', streamUrl: url, hls: true),
      );
      expect(engine.liveLoads, [(url, true)]);
    },
  );

  test('resolver rejects HTTP error even if typed as audio', () async {
    final r = StreamResolver(
      createClient: () => MockClient(
        (_) async =>
            http.Response('', 404, headers: {'content-type': 'audio/mpeg'}),
      ),
    );
    addTearDown(r.dispose);
    await expectLater(
      r.resolve('https://radio.test/a.m3u'),
      throwsA(
        isA<http.ClientException>().having(
          (error) => error.message,
          'message',
          'Playlist answered 404',
        ),
      ),
    );
  });

  test(
    'relative entries are relative to the final URL after redirect',
    () async {
      final r = StreamResolver(createClient: Redirected.new);
      addTearDown(r.dispose);
      expect(
        await r.resolve('https://radio.test/path/a.m3u'),
        'https://cdn.test/other/stream.m3u8',
      );
    },
  );

  test('playlist skips non-HTTP entries and keeps HLS', () async {
    final r = StreamResolver(
      createClient: () => MockClient(
        (_) async => http.Response(
          '#EXTM3U\nfile:///song.mp3\nftp://radio.test/a\nnext.m3u8\n',
          200,
        ),
      ),
    );
    addTearDown(r.dispose);
    expect(
      await r.resolve('https://radio.test/path/a.m3u'),
      'https://radio.test/path/next.m3u8',
    );
  });

  test(
    'headers arriving after the deadline are discarded, body never listened',
    () => fakeAsync((clock) {
      final headers = Completer<http.StreamedResponse>();
      final r = StreamResolver(
        createClient: () => MockClient.streaming((_, _) => headers.future),
      );
      final body = StreamController<List<int>>();
      Object? error;
      unawaited(
        r
            .resolve('https://radio.test/a.m3u')
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      clock.elapse(const Duration(seconds: 10));
      expect(error, isA<TimeoutException>());
      headers.complete(http.StreamedResponse(body.stream, 200));
      clock.flushMicrotasks();
      expect(body.hasListener, isFalse);
      unawaited(body.close());
      r.dispose();
    }),
  );
}
