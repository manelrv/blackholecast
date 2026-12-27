import 'package:blackholecast/domain/desktop_open.dart';
import 'package:blackholecast/domain/file_drop.dart';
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

    test('a string with a scheme is a URL, never a path: only share links '
        'and local file: URLs are taken', () {
      for (final arg in [
        'blackholecast://other/export.opml',
        'https://example.com/export.zip',
        'ftp://host/a.opml',
        'file://server/share/a.opml',
        'file:///home/ana/a.opml?x=1',
        'file:///home/ana/a.mp3',
        'x-scheme:a.opml',
      ]) {
        expect(classifyDesktopOpen(arg), isNull, reason: arg);
      }
    });

    test('a local file URI cannot produce a Windows network path', () {
      for (final url in [
        'file:////server/share/feed.opml',
        'file://localhost//server/share/feed.opml',
        'file://localhost/%5Cserver%5Cshare%5Cfeed.opml',
      ]) {
        expect(classifyDesktopOpen(url), isNull, reason: url);
      }
    });

    test('device forms and mixed leading separators are refused too', () {
      for (final url in [
        'file://localhost/%5C%5C%3F%5CC:%5Cfeed.opml',
        'file:///%5C/server/feed.opml',
        'file:///%2F%5Cserver/feed.opml',
      ]) {
        expect(classifyDesktopOpen(url), isNull, reason: url);
      }
    });

    test('a drive-relative path is a path, not a URL scheme', () {
      for (final arg in ['C:feeds.opml', 'd:export.zip']) {
        final item = classifyDesktopOpen(arg);
        expect(item, isA<DesktopOpenFile>(), reason: arg);
        expect((item as DesktopOpenFile).path, arg);
      }
      expect(classifyDesktopOpen('c:notes.txt'), isNull);
    });

    test('a local file: URL becomes its path', () {
      for (final (url, path) in [
        ('file:///home/ana/My%20Podcasts.opml', '/home/ana/My Podcasts.opml'),
        ('file://localhost/home/ana/a.zip', '/home/ana/a.zip'),
        ('FILE:///home/ana/a.OPML', '/home/ana/a.OPML'),
        ('file:///C:/Users/Ana/a.opml', 'C:/Users/Ana/a.opml'),
      ]) {
        final item = classifyDesktopOpen(url);
        expect(item, isA<DesktopOpenFile>(), reason: url);
        expect((item as DesktopOpenFile).path, path, reason: url);
      }
    });

    test('a malformed file: URL is ignored, not thrown', () {
      expect(classifyDesktopOpen('file:///home/%zz/a.opml'), isNull);
      expect(classifyDesktopOpen('blackholecast://share/%zz'), isNull);
    });

    test('a Windows drive path is a path, not a URL', () {
      expect(
        classifyDesktopOpen(r'C:\Users\Ana\a.opml'),
        isA<DesktopOpenFile>(),
      );
      expect(classifyDesktopOpen('d:/x/a.zip'), isA<DesktopOpenFile>());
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

  group('planDesktopDrop', () {
    DroppedFile f(String path, int token) =>
        DroppedFile(path: path, token: token);

    test('audio and other files go to My files, none to the archive flow', () {
      final plan = planDesktopDrop([f('/m/a.mp3', 1), f('/m/b.txt', 2)]);
      expect(plan.refused, isFalse);
      expect(plan.archive, isNull);
      expect(plan.others.map((d) => d.token), [1, 2]);
    });

    test('one .opml (or .zip) is the archive, the rest keep going to My '
        'files', () {
      final plan = planDesktopDrop([
        f('/m/a.mp3', 1),
        f(r'C:\m\Podcasts.OPML', 2),
      ]);
      expect(plan.refused, isFalse);
      expect(plan.archive?.token, 2);
      expect(plan.others.map((d) => d.token), [1]);
      expect(planDesktopDrop([f('/m/x.zip', 3)]).archive?.token, 3);
    });

    test('more than one .opml/.zip is refused as a whole, as on macOS', () {
      final plan = planDesktopDrop([
        f('/m/a.opml', 1),
        f('/m/b.zip', 2),
        f('/m/c.mp3', 3),
      ]);
      expect(plan.refused, isTrue);
      expect(plan.archive, isNull);
      expect(plan.others, isEmpty);
    });
  });
}
