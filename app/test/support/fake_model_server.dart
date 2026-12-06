import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A fake HTTP server for the model download: serves [bytes], honours
/// `Range: bytes=N-` and `bytes=N-M` like the real host (206 with `Content-Range`), and can be
/// told to cut the connection, ignore Range, answer an error or wait.
class FakeModelServer extends http.BaseClient {
  FakeModelServer(this.bytes);

  Uint8List bytes;

  /// Every request received, in order.
  final requests = <http.BaseRequest>[];

  /// Size of each body chunk.
  int chunkSize = 50000;

  /// After this many body bytes of one response the connection fails.
  int? interruptAfter;

  /// After this many body bytes the body ends quietly (a short file).
  int? endAfter;

  /// Answer 200 with the whole file even when a Range is asked.
  bool ignoreRange = false;

  /// Answer this status with no body instead of the file.
  int? failWith;

  /// After the first chunk the body waits for this.
  Completer<void>? gate;

  /// Completes when the first chunk of a response was handed out.
  final firstChunk = Completer<void>();

  int get rangeRequests =>
      requests.where((r) => r.headers.containsKey('range')).length;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (failWith != null) {
      return http.StreamedResponse(
        Stream<List<int>>.empty(),
        failWith!,
        request: request,
      );
    }
    var start = 0;
    var stop = bytes.length;
    var status = 200;
    final headers = <String, String>{};
    final range = request.headers['range'];
    if (range != null && !ignoreRange) {
      final match = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
      start = int.parse(match!.group(1)!);
      if (match.group(2)!.isNotEmpty) {
        stop = (int.parse(match.group(2)!) + 1).clamp(0, bytes.length);
      }
      if (start >= bytes.length) {
        return http.StreamedResponse(
          Stream<List<int>>.empty(),
          416,
          request: request,
        );
      }
      status = 206;
      headers['content-range'] = 'bytes $start-${stop - 1}/${bytes.length}';
    }
    return http.StreamedResponse(
      _body(start, stop),
      status,
      contentLength: stop - start,
      headers: headers,
      request: request,
    );
  }

  Stream<List<int>> _body(int start, int stop) async* {
    var sent = 0;
    var at = start;
    while (at < stop) {
      if (interruptAfter != null && sent >= interruptAfter!) {
        throw http.ClientException('connection lost');
      }
      if (endAfter != null && sent >= endAfter!) return;
      final end = (at + chunkSize).clamp(0, stop);
      yield bytes.sublist(at, end);
      sent += end - at;
      at = end;
      if (!firstChunk.isCompleted) firstChunk.complete();
      if (gate != null) await gate!.future;
      await Future<void>.delayed(Duration.zero);
    }
  }
}
