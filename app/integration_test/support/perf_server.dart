// Offline content for the device performance test (integration_test/
// perf_library_test.dart): podcast feeds, cover JPEGs and one audio file,
// served on localhost by an HTTP server in its own isolate, so serving and
// generating never takes time from the UI isolate being measured.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A running [PerfServer]; [baseUrl] has no trailing slash.
class PerfServer {
  PerfServer._(this.baseUrl, this._isolate);

  final String baseUrl;
  final Isolate _isolate;

  /// Starts the server for [feedCount] feeds and completes once it listens
  /// (after the cover pool is generated, which takes some seconds).
  static Future<PerfServer> start({required int feedCount}) async {
    final ready = ReceivePort();
    final isolate = await Isolate.spawn(_serve, (ready.sendPort, feedCount));
    final port = await ready.first as int;
    return PerfServer._('http://127.0.0.1:$port', isolate);
  }

  Uri feedUrl(int i) => Uri.parse('$baseUrl/feed/$i.xml');

  /// An OPML file with every feed.
  String opml(int feedCount) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<opml version="2.0"><head><title>perf</title></head><body>\n',
    );
    for (var i = 0; i < feedCount; i++) {
      b.writeln(
        '<outline type="rss" text="Perf podcast $i" '
        'xmlUrl="${feedUrl(i)}"/>',
      );
    }
    b.write('</body></opml>');
    return b.toString();
  }

  void stop() => _isolate.kill(priority: Isolate.immediate);
}

/// Episodes of feed [i]: most feeds have 100-300, every 20th has 1,000-3,000.
int episodeCount(int i) =>
    i % 20 == 0 ? 1000 + (i * 37) % 2001 : 100 + (i * 53) % 201;

/// Sides of the cover pool: real JPEGs of 1000-3000 px, shared by the feeds
/// (each feed still has its own cover URL, so each is downloaded, resized and
/// cached on its own).
const _coverSides = [1000, 1400, 1800, 2000, 2200, 2500, 2800, 3000];

Future<void> _serve((SendPort, int) args) async {
  final (ready, feedCount) = args;
  final covers = [
    for (var i = 0; i < _coverSides.length; i++)
      await Isolate.run(() => _coverJpeg(_coverSides[i], i)),
  ];
  final audio = _silentWav(const Duration(minutes: 3));
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  ready.send(server.port);
  final base = 'http://127.0.0.1:${server.port}';
  await for (final request in server) {
    try {
      await _handle(request, base, feedCount, covers, audio);
    } catch (_) {
      await request.response.close().catchError((_) {});
    }
  }
}

Future<void> _handle(
  HttpRequest request,
  String base,
  int feedCount,
  List<Uint8List> covers,
  Uint8List audio,
) async {
  final response = request.response;
  final path = request.uri.path;
  final id = int.tryParse(
    RegExp(r'(\d+)\.\w+$').firstMatch(path)?.group(1) ?? '',
  );
  if (path.startsWith('/feed/') && id != null && id < feedCount) {
    final body = utf8.encode(_feedXml(id, base));
    response.headers.contentType = ContentType('application', 'rss+xml');
    response.headers.contentLength = body.length;
    response.add(body);
  } else if (path.startsWith('/cover/') && id != null) {
    final body = covers[id % covers.length];
    response.headers.contentType = ContentType('image', 'jpeg');
    response.headers.contentLength = body.length;
    response.add(body);
  } else if (path == '/audio/silence.wav') {
    _sendRange(request, audio);
  } else {
    response.statusCode = HttpStatus.notFound;
  }
  await response.close();
}

/// Bytes [Range] aware, so the player can seek.
void _sendRange(HttpRequest request, Uint8List bytes) {
  final response = request.response;
  response.headers.contentType = ContentType('audio', 'wav');
  response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
  final range = RegExp(r'bytes=(\d*)-(\d*)')
      .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
  if (range == null) {
    response.headers.contentLength = bytes.length;
    response.add(bytes);
    return;
  }
  final start = int.tryParse(range.group(1)!) ?? 0;
  final end = min(
    int.tryParse(range.group(2)!) ?? bytes.length - 1,
    bytes.length - 1,
  );
  response.statusCode = HttpStatus.partialContent;
  response.headers.set(
    HttpHeaders.contentRangeHeader,
    'bytes $start-$end/${bytes.length}',
  );
  response.headers.contentLength = end - start + 1;
  response.add(Uint8List.sublistView(bytes, start, end + 1));
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _rfc822(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_days[t.weekday - 1]}, ${two(t.day)} ${_months[t.month - 1]} '
      '${t.year} ${two(t.hour)}:${two(t.minute)}:00 +0000';
}

String _feedXml(int i, String base) {
  final rng = Random(i);
  final newest = DateTime.utc(2026, 12, 1, 6);
  final b = StringBuffer()
    ..write(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">'
      '<channel><title>Perf podcast $i</title><link>$base/site/$i</link>'
      '<language>en</language>'
      '<description><![CDATA[<p>Perf podcast $i: a <b>generated</b> show '
      'for frame timing tests.</p>]]></description>'
      '<itunes:author>Perf author $i</itunes:author>'
      '<itunes:image href="$base/cover/$i.jpg"/>',
    );
  for (var k = 0; k < episodeCount(i); k++) {
    final date = newest.subtract(Duration(days: k * (1 + i % 5), hours: k % 7));
    final secs = 600 + rng.nextInt(3000);
    b.write(
      '<item><title>Episode ${episodeCount(i) - k}: topic ${rng.nextInt(9999)}</title>'
      '<guid isPermaLink="false">perf-$i-$k</guid>'
      '<pubDate>${_rfc822(date)}</pubDate>'
      '<itunes:duration>$secs</itunes:duration>'
      '<enclosure url="$base/audio/silence.wav" length="1" type="audio/wav"/>'
      '<description><![CDATA[<p>${_words(rng, 40)}</p>'
      '<ul><li>${_words(rng, 6)}</li><li>${_words(rng, 6)}</li></ul>'
      '<p>Links: <a href="$base/site/$i/$k">notes</a> and '
      '<a href="https://example.com/$i/$k">sponsor</a>. <em>${_words(rng, 25)}</em></p>'
      ']]></description></item>',
    );
  }
  b.write('</channel></rss>');
  return b.toString();
}

const _lexicon = [
  'podcast',
  'story',
  'history',
  'science',
  'interview',
  'guest',
  'music',
  'city',
  'market',
  'future',
  'language',
  'garden',
  'machine',
  'history',
  'travel',
  'writing',
  'memory',
  'signal',
  'planet',
  'orbit',
  'coffee',
];

String _words(Random rng, int n) =>
    [for (var i = 0; i < n; i++) _lexicon[rng.nextInt(_lexicon.length)]]
        .join(' ');

/// A noisy gradient (noise keeps the JPEG a realistic few hundred KB).
Uint8List _coverJpeg(int side, int seed) {
  final bytes = Uint8List(side * side * 3);
  var state = 0x9E3779B9 + seed;
  var p = 0;
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      final n = (state >> 24) & 0x3F;
      bytes[p++] = (x * 192 ~/ side + n + seed * 8) & 0xFF;
      bytes[p++] = (y * 192 ~/ side + n) & 0xFF;
      bytes[p++] = ((x + y) * 96 ~/ side + n + seed * 16) & 0xFF;
    }
  }
  final image = img.Image.fromBytes(
    width: side,
    height: side,
    bytes: bytes.buffer,
    numChannels: 3,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

/// 8 kHz mono 16-bit PCM silence.
Uint8List _silentWav(Duration length) {
  const rate = 8000;
  final data = rate * 2 * length.inSeconds;
  final out = ByteData(44 + data);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + data, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out.setUint32(16, 16, Endian.little);
  out.setUint16(20, 1, Endian.little);
  out.setUint16(22, 1, Endian.little);
  out.setUint32(24, rate, Endian.little);
  out.setUint32(28, rate * 2, Endian.little);
  out.setUint16(32, 2, Endian.little);
  out.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  out.setUint32(40, data, Endian.little);
  return out.buffer.asUint8List();
}
