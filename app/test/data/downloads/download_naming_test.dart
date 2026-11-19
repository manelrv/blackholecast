import 'dart:math';

import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final feed = Uri.parse('https://a.example.com/feed');

  test('the key hash is stable and hides the episode', () {
    final id = downloadKeyHash(feed, 'g1');
    expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(downloadKeyHash(feed, 'g1'), id);
    expect(downloadKeyHash(feed, 'g2'), isNot(id));
    expect(
      downloadKeyHash(Uri.parse('https://b.example.com/feed'), 'g1'),
      isNot(id),
    );
    expect(id, isNot(contains('g1')));
  });

  test('the same feed in another spelling gives the same hash', () {
    expect(
      downloadKeyHash(Uri.parse('HTTPS://A.example.com:443/feed#x'), 'g1'),
      downloadKeyHash(feed, 'g1'),
    );
  });

  test('separating feed and GUID avoids collisions', () {
    expect(
      downloadKeyHash(Uri.parse('https://a.example.com/feed'), 'x'),
      isNot(downloadKeyHash(Uri.parse('https://a.example.com/feedx'), '')),
    );
  });

  group('file name = hash + attempt + original extension', () {
    String name(String url, [String? mime, Random? random]) =>
        newDownloadFileName(
          feed,
          'g1',
          Uri.parse(url),
          mime,
          wifiOnly: true,
          random: random,
        );
    final hash = downloadKeyHash(feed, 'g1');

    test('every attempt gets its own name', () {
      final random = Random(7);
      final names = {
        for (var i = 0; i < 50; i++)
          name('https://cdn.example.com/a.mp3', null, random),
      };
      expect(names, hasLength(50));
      for (final n in names) {
        expect(n, startsWith('$hash-'));
        expect(isManagedFileName(n), isTrue);
      }
    });

    test('uses the extension of the enclosure path, lower case', () {
      expect(
        name('https://cdn.example.com/a/b/Ep%201.MP3?x=1'),
        endsWith('.mp3'),
      );
      expect(name('https://cdn.example.com/x.m4a'), endsWith('.m4a'));
    });

    test('falls back to the MIME type, then mp3', () {
      expect(
        name('https://cdn.example.com/stream', 'audio/mp4'),
        endsWith('.m4a'),
      );
      expect(
        name('https://cdn.example.com/stream', 'audio/ogg'),
        endsWith('.ogg'),
      );
      expect(
        name('https://cdn.example.com/stream', 'audio/x-unknown'),
        endsWith('.mp3'),
      );
      expect(name('https://cdn.example.com/stream'), endsWith('.mp3'));
    });

    test('never copies an odd or long extension from the URL', () {
      expect(name('https://cdn.example.com/a.verylongext'), endsWith('.mp3'));
      expect(name('https://cdn.example.com/a.m p3'), endsWith('.mp3'));
      expect(name('https://cdn.example.com/dir.v2/file'), endsWith('.mp3'));
    });

    test('the task id is the name without the extension', () {
      final n = name('https://x.example.com/a.mp3');
      final id = taskIdOfFileName(n);
      expect(n, '$id.mp3');
      expect(id, matches(RegExp(r'^[0-9a-f]{32}-[0-9a-f]{8}$')));
    });

    test('the next attempt keeps hash and extension, changes the rest', () {
      final first = name('https://x.example.com/a.m4a');
      final next = nextAttemptFileName(first, wifiOnly: true);
      expect(next, isNot(first));
      expect(next, startsWith('$hash-'));
      expect(next, endsWith('.m4a'));
      expect(isManagedFileName(next), isTrue);
    });

    test(
      'a name from before attempts existed is still valid and renewable',
      () {
        final legacy = '$hash.mp3';
        expect(isManagedFileName(legacy), isTrue);
        final next = nextAttemptFileName(legacy, wifiOnly: true);
        expect(next, startsWith('$hash-'));
        expect(next, endsWith('.mp3'));
        expect(isManagedFileName(next), isTrue);
      },
    );
  });

  group('only our own names may be unlinked', () {
    final good = '${downloadKeyHash(feed, 'g1')}-0123abcd.mp3';

    test('accepts hash, optional attempt and a plain extension', () {
      expect(isManagedFileName(good), isTrue);
      expect(isManagedFileName('${downloadKeyHash(feed, 'g1')}.opus'), isTrue);
    });

    test('rejects paths, traversal and foreign names', () {
      for (final bad in [
        '',
        '../$good',
        '/$good',
        'dir/$good',
        r'dir\' + good,
        '$good/',
        '..',
        '.',
        'orphan.mp3',
        good.toUpperCase(),
        '${good}xxxx',
        '${downloadKeyHash(feed, 'g1').substring(1)}.mp3',
        '${downloadKeyHash(feed, 'g1')}-0123abc.mp3',
        '${downloadKeyHash(feed, 'g1')}.mp3.exe',
        '${downloadKeyHash(feed, 'g1')}.',
        '$good\n',
        '$good\u0000',
      ]) {
        expect(isManagedFileName(bad), isFalse, reason: bad);
      }
    });
  });

  group('the Wi-Fi policy travels with the attempt', () {
    final hash = downloadKeyHash(feed, 'g1');

    test('a new attempt records the policy it was requested with', () {
      final random = Random(3);
      for (var i = 0; i < 40; i++) {
        final wifi = newDownloadFileName(
          feed,
          'g1',
          Uri.parse('https://x.example.com/a.mp3'),
          null,
          wifiOnly: true,
          random: random,
        );
        final mobile = newDownloadFileName(
          feed,
          'g1',
          Uri.parse('https://x.example.com/a.mp3'),
          null,
          wifiOnly: false,
          random: random,
        );
        expect(wifiOnlyOfFileName(wifi), isTrue);
        expect(wifiOnlyOfFileName(mobile), isFalse);
        expect(isManagedFileName(wifi), isTrue);
        expect(isManagedFileName(mobile), isTrue);
      }
    });

    test('the next attempt can change the policy', () {
      final first = newDownloadFileName(
        feed,
        'g1',
        Uri.parse('https://x.example.com/a.mp3'),
        null,
        wifiOnly: true,
      );
      final mobile = nextAttemptFileName(first, wifiOnly: false);
      expect(wifiOnlyOfFileName(mobile), isFalse);
      expect(mobile, startsWith('$hash-'));
      expect(
        wifiOnlyOfFileName(nextAttemptFileName(mobile, wifiOnly: true)),
        isTrue,
      );
    });

    test(
      'a name from before attempts reads as Wi-Fi only (the safe default)',
      () {
        expect(wifiOnlyOfFileName('$hash.mp3'), isTrue);
      },
    );

    test('a name that is not ours reads as Wi-Fi only', () {
      expect(wifiOnlyOfFileName('whatever'), isTrue);
    });
  });
}
