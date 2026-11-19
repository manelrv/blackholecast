import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final feed = Uri.parse('https://a.example.com/feed');

  test('the task id is a stable hash of feed URL and GUID', () {
    final id = downloadTaskId(feed, 'g1');
    expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(downloadTaskId(feed, 'g1'), id);
    expect(downloadTaskId(feed, 'g2'), isNot(id));
    expect(
      downloadTaskId(Uri.parse('https://b.example.com/feed'), 'g1'),
      isNot(id),
    );
    expect(id, isNot(contains('g1')));
  });

  test('the same feed in another spelling gives the same id', () {
    expect(
      downloadTaskId(Uri.parse('HTTPS://A.example.com:443/feed#x'), 'g1'),
      downloadTaskId(feed, 'g1'),
    );
  });

  test('separating feed and GUID avoids collisions', () {
    expect(
      downloadTaskId(Uri.parse('https://a.example.com/feed'), 'x'),
      isNot(downloadTaskId(Uri.parse('https://a.example.com/feedx'), '')),
    );
  });

  group('file name = hash + original extension', () {
    String name(String url, [String? mime]) =>
        downloadFileName(feed, 'g1', Uri.parse(url), mime);
    final id = downloadTaskId(feed, 'g1');

    test('uses the extension of the enclosure path, lower case', () {
      expect(name('https://cdn.example.com/a/b/Ep%201.MP3?x=1'), '$id.mp3');
      expect(name('https://cdn.example.com/x.m4a'), '$id.m4a');
    });

    test('falls back to the MIME type, then mp3', () {
      expect(name('https://cdn.example.com/stream', 'audio/mp4'), '$id.m4a');
      expect(name('https://cdn.example.com/stream', 'audio/ogg'), '$id.ogg');
      expect(
        name('https://cdn.example.com/stream', 'audio/x-unknown'),
        '$id.mp3',
      );
      expect(name('https://cdn.example.com/stream'), '$id.mp3');
    });

    test('never copies an odd or long extension from the URL', () {
      expect(name('https://cdn.example.com/a.verylongext'), '$id.mp3');
      expect(name('https://cdn.example.com/a.m p3'), '$id.mp3');
      expect(name('https://cdn.example.com/dir.v2/file'), '$id.mp3');
    });

    test('the task id is the name without the extension', () {
      expect(taskIdOfFileName(name('https://x.example.com/a.mp3')), id);
    });
  });
}
