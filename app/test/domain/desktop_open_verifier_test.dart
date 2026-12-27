import 'package:blackholecast/domain/desktop_open.dart';
import 'package:flutter_test/flutter_test.dart';

/// A single letter and a colon is a drive only on Windows (and only without
/// `?` or `#`, which Windows file names cannot hold); elsewhere it is a URI
/// scheme like any other.
void main() {
  test('x:opaque?filename=feed.opml is no file, on Linux or on Windows', () {
    for (final windows in [false, true]) {
      expect(
        classifyDesktopOpen('x:opaque?filename=feed.opml', windows: windows),
        isNull,
        reason: 'windows: $windows',
      );
    }
    expect(classifyDesktopOpen('x:a#b.opml', windows: true), isNull);
  });

  test('file://LOCALHOST/C:/Test/My%20Feeds.OPML is a file on Windows', () {
    final item = classifyDesktopOpen(
      'file://LOCALHOST/C:/Test/My%20Feeds.OPML',
      windows: true,
    );
    expect(item, isA<DesktopOpenFile>());
    expect((item as DesktopOpenFile).path, 'C:/Test/My Feeds.OPML');
  });

  test('X:My Feeds.OPML is a drive-relative path on Windows only', () {
    final item = classifyDesktopOpen('X:My Feeds.OPML', windows: true);
    expect(item, isA<DesktopOpenFile>());
    expect((item as DesktopOpenFile).path, 'X:My Feeds.OPML');
    expect(classifyDesktopOpen('X:My Feeds.OPML', windows: false), isNull);
  });

  test('on Linux a drive-looking path is a URI, so it is refused', () {
    expect(classifyDesktopOpen(r'C:\Users\a.opml', windows: false), isNull);
    expect(classifyDesktopOpen('d:/x/a.zip', windows: false), isNull);
  });
}
