import 'package:blackholecast/domain/desktop_open.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('classifyDesktopOpen (an argument of the command line)', () {
    test('an .opml or .zip path is a file, whatever the case or the '
        'separators', () {
      for (final path in [
        r'C:\Users\Ana\Downloads\Podcasts.opml',
        '/home/ana/podcasts.OPML',
        '/run/user/1000/doc/ab12/export.zip',
      ]) {
        final item = classifyDesktopOpen(path);
        expect(item, isA<DesktopOpenFile>(), reason: path);
        expect((item as DesktopOpenFile).path, path);
      }
    });

    test('a share link is a share, https or the custom scheme, with its '
        'minute', () {
      final https = classifyDesktopOpen(
        'https://share.blackholecast.com/abcd2345x?t=90',
      );
      expect(
        https,
        isA<DesktopOpenShare>().having(
          (s) => s.link,
          'link',
          const ShareLink('abcd2345x', startAt: Duration(seconds: 90)),
        ),
      );
      final custom = classifyDesktopOpen('blackholecast://share/abcd2345x');
      expect(
        custom,
        isA<DesktopOpenShare>().having(
          (s) => s.link,
          'link',
          const ShareLink('abcd2345x'),
        ),
      );
    });

    test('anything else is ignored: flags, other files, other hosts, an '
        'empty argument', () {
      for (final arg in [
        '',
        '--dart-define=x=1',
        '/home/ana/song.mp3',
        '/home/ana/opml',
        'https://example.com/abcd2345x',
        'blackholecast://other/abcd2345x',
        'blackholecast://share/',
      ]) {
        expect(classifyDesktopOpen(arg), isNull, reason: arg);
      }
    });
  });
}
