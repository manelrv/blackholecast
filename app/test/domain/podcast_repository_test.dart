import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeFeedUrl', () {
    String n(String url) => normalizeFeedUrl(Uri.parse(url)).toString();

    test('lower-cases scheme and host, keeps path case', () {
      expect(n('HTTPS://Example.COM/Feed.XML'), 'https://example.com/Feed.XML');
    });

    test('removes the default port only', () {
      expect(n('http://example.com:80/f'), 'http://example.com/f');
      expect(n('https://example.com:443/f'), 'https://example.com/f');
      expect(n('https://example.com:80/f'), 'https://example.com:80/f');
      expect(n('http://example.com:8080/f'), 'http://example.com:8080/f');
    });

    test('removes fragment and userinfo, keeps the query', () {
      expect(
        n('https://user:pw@example.com/f?token=AbC#frag'),
        'https://example.com/f?token=AbC',
      );
    });
  });

  test('FeedCredentials never prints its values', () {
    const c = FeedCredentials(username: 'tok', password: 'secret');
    expect(c.toString(), isNot(contains('tok')));
    expect(c.toString(), isNot(contains('secret')));
  });
}
