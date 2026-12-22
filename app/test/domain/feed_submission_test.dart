import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/feed_submission.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mirror of `TestSubmitValidation` and `TestSubmitAcceptsPlainAndLookalikeQueries`
/// in server/internal/httpapi/submit_test.go.
final refused = <String, String>{
  'empty': '',
  'relative': '/feed.xml',
  'no host': 'https:///feed',
  'ftp': 'ftp://a.example/feed',
  'file': 'file:///etc/passwd',
  'userinfo': 'https://user:pw@a.example/feed',
  'user only': 'https://user@a.example/feed',
  'empty userinfo': 'https://@a.example/feed',
  'spaces': 'https://a.example/a b',
  'control char': 'https://a.example/a\u0001b',
  'too long': 'https://a.example/${'a' * 2100}',
  'token': 'https://a.example/feed?token=abc',
  'key': 'https://a.example/feed?x=1&key=abc',
  'auth': 'https://a.example/feed?auth=abc',
  'secret': 'https://a.example/feed?secret=abc',
  'sig': 'https://a.example/feed?sig=abc',
  'signature': 'https://a.example/feed?signature=abc',
  'password': 'https://a.example/feed?password=abc',
  'pass': 'https://a.example/feed?pass=abc',
  'user': 'https://a.example/feed?user=abc',
  'uid': 'https://a.example/feed?uid=abc',
  'id_token': 'https://a.example/feed?id_token=abc',
  'upper': 'https://a.example/feed?TOKEN=abc',
  'mixed': 'https://a.example/feed?Id_Token=abc',
  'no value': 'https://a.example/feed?token',
  'encoded name': 'https://a.example/feed?%74oken=abc',
  'second of many': 'https://a.example/feed?a=1&b=2&Signature=3',
  'semicolon': 'https://a.example/feed?a=1;token=3',
  'amz sig': 'https://b.s3.amazonaws.com/f.xml?X-Amz-Signature=abc',
  'amz cred': 'https://b.s3.amazonaws.com/f.xml?X-Amz-Credential=abc',
  'amz token': 'https://b.s3.amazonaws.com/f.xml?X-Amz-Security-Token=abc',
  'aws key id': 'https://b.s3.amazonaws.com/f.xml?AWSAccessKeyId=abc&Expires=1',
  'cf key pair': 'https://d.cloudfront.net/f.xml?Key-Pair-Id=K1',
  'cf policy': 'https://d.cloudfront.net/f.xml?Policy=abc',
  'expires+sig': 'https://a.example/f.xml?Expires=1&Signature=abc',
  'expires+kpi': 'https://a.example/f.xml?expires=1&key-pair-id=K',
  'gcs access id': 'https://storage.googleapis.com/b/f.xml?GoogleAccessId=a@b',
  'goog sig': 'https://storage.googleapis.com/b/f.xml?X-Goog-Signature=abc',
  'goog cred': 'https://storage.googleapis.com/b/f.xml?x-goog-credential=abc',
  'azure sas': 'https://a.blob.core.windows.net/c/f.xml?sv=2022-11-02&se=2030-01-01&sp=r&sig=abc',
  'se+sp+sig': 'https://a.example/f.xml?se=1&sp=r&SIG=abc',
  'encoded amz': 'https://a.example/f.xml?X%2DAmz%2DSignature=abc',
  // Private feeds by path word or paid-feed host (T11 S7), mirror of
  // `privateFeeds` in server/internal/httpapi/shares_test.go.
  'path private': 'https://feeds.example.com/private/abc123/feed.xml',
  'path token': 'https://feeds.example.com/show/token-abc123.xml',
  'path upper': 'https://feeds.example.com/SECRET/abc.xml',
  'path auth': 'https://feeds.example.com/auth/abc.xml',
  'path premium': 'https://feeds.example.com/premium_feed/abc.xml',
  'path members': 'https://feeds.example.com/members/abc.xml',
  'path member': 'https://feeds.example.com/member/abc.xml',
  'path subscriber': 'https://feeds.example.com/subscriber/abc.xml',
  'path subscribers': 'https://feeds.example.com/subscribers/abc.xml',
  'path patron': 'https://feeds.example.com/patron/abc.xml',
  'path patrons': 'https://feeds.example.com/patrons.xml',
  'path encoded': 'https://feeds.example.com/%70rivate/abc.xml',
  'supercast': 'https://feeds.supercast.com/episodes/abc123.rss',
  'supercast sub': 'https://show.supercast.com/feeds/abc123',
  'patreon www': 'https://www.patreon.com/rss/creator',
  'patreon': 'https://patreon.com/rss/creator',
  'memberful': 'https://feeds.memberful.com/abc.rss',
  'supportingcast': 'https://show.supportingcast.fm/content/abc.rss',
  'host case and dot': 'https://SHOW.Supercast.com./feeds/abc',
};

final accepted = <String>[
  'https://a.example/feed.xml',
  'http://a.example/feed?format=rss&page=2',
  'https://a.example/feed?tokens=1&keyword=2&identity=3&passport=4',
  'https://a.example/tokens/keyword/privateer/feed.xml',
  'https://feeds.acast.com/public/shows/69779e4cf4b515342e3b249c',
  'https://anchor.fm/s/10e30d900/podcast/rss',
  'https://rss.libsyn.com/shows/89874/destinations/444979.xml',
  'https://feeds.ivoox.com/feed_fg_f142809_filtro_1.xml',
  'https://feeds.example.com/privateer/tokens/keyword/authors/premiums/membership.xml',
  'https://feeds.megaphone.fm/ABCD1234567890',
  'https://notsupercast.com/feed.xml',
  'https://supercast.com.example.org/feed.xml',
  'https://a.example/feed?expires=1&sp=r&se=2&sv=3',
  'https://a.example/feed.xml#token=1',
];

typedef Sent = ({String token, String url});

class Rig {
  Rig({
    this.token = 'tok',
    this.stored = false,
    this.answer = SubmitResult.submitted,
    this.error,
  }) {
    submitter = FeedSubmitter(
      accessToken: () async => token,
      hasStoredCredentials: (_) async => stored,
      send: (t, u) async {
        sent.add((token: t, url: u));
        if (error != null) throw error!;
        return answer;
      },
      log: logs.add,
    );
  }

  String? token;
  bool stored;
  SubmitResult answer;
  Object? error;
  final sent = <Sent>[];
  final logs = <String>[];
  late final FeedSubmitter submitter;
}

void main() {
  test('decoded path boundaries match the server without throwing', () {
    // Go splits on anything but Unicode letters and decimal digits, and an
    // invalid UTF-8 byte is a boundary too.
    expect(
      isSubmittableFeedUrl('https://feeds.example.org/private%C2%B2/rss'),
      isFalse,
    );
    expect(
      isSubmittableFeedUrl('https://feeds.example.org/%FF-token/rss'),
      isFalse,
    );
    expect(
      isSubmittableFeedUrl('https://feeds.example.org/%FFshow/rss'),
      isTrue,
    );
  });

  group('isSubmittableFeedUrl (mirror of the server rules)', () {
    for (final e in refused.entries) {
      test(
        'refuses ${e.key}',
        () => expect(isSubmittableFeedUrl(e.value), isFalse),
      );
    }
    for (final url in accepted) {
      test('accepts $url', () => expect(isSubmittableFeedUrl(url), isTrue));
    }
  });

  group('FeedSubmitter', () {
    test(
      'sends the feed URL with the access token and reports the result',
      () async {
        final rig = Rig();
        final result = await rig.submitter.submit(
          Uri.parse('https://a.example/f.xml'),
        );
        expect(result, SubmitResult.submitted);
        expect(rig.sent, [(token: 'tok', url: 'https://a.example/f.xml')]);
      },
    );

    test('reports known', () async {
      final rig = Rig(answer: SubmitResult.known);
      expect(
        await rig.submitter.submit(Uri.parse('https://a.example/f.xml')),
        SubmitResult.known,
      );
    });

    for (final e in refused.entries) {
      // A Uri drops an empty userinfo (so nothing of it is ever sent).
      if (e.key == 'empty userinfo' ||
          e.value.isEmpty ||
          e.value.contains(' ') ||
          e.value.contains('\u0001')) {
        continue; // not representable as a Uri
      }
      test('no call for ${e.key}', () async {
        final rig = Rig();
        final uri = Uri.tryParse(e.value);
        if (uri == null) return;
        expect(await rig.submitter.submit(uri), isNull);
        expect(rig.sent, isEmpty);
      });
    }

    test('no call when the form carried credentials', () async {
      final rig = Rig();
      final result = await rig.submitter.submit(
        Uri.parse('https://a.example/f.xml'),
        withCredentials: true,
      );
      expect(result, isNull);
      expect(rig.sent, isEmpty);
    });

    test('no call when credentials are stored for the feed', () async {
      final rig = Rig(stored: true);
      expect(
        await rig.submitter.submit(Uri.parse('https://a.example/f.xml')),
        isNull,
      );
      expect(rig.sent, isEmpty);
    });

    test('signed out: no call, and it does not use up the feed', () async {
      final rig = Rig(token: null);
      final url = Uri.parse('https://a.example/f.xml');
      expect(await rig.submitter.submit(url), isNull);
      expect(rig.sent, isEmpty);
      rig.token = 'tok';
      expect(await rig.submitter.submit(url), SubmitResult.submitted);
      expect(rig.sent, hasLength(1));
    });

    test('at most once per feed per session, also concurrently', () async {
      final rig = Rig();
      final url = Uri.parse('https://a.example/f.xml');
      final both = await Future.wait([
        rig.submitter.submit(url),
        rig.submitter.submit(Uri.parse('HTTPS://A.example/f.xml')),
      ]);
      expect(both.whereType<SubmitResult>(), hasLength(1));
      expect(await rig.submitter.submit(url), isNull);
      expect(rig.sent, hasLength(1));
      await rig.submitter.submit(Uri.parse('https://b.example/f.xml'));
      expect(rig.sent, hasLength(2));
    });

    test('a failure is silent, not retried, and logs no URL', () async {
      final rig = Rig(
        error: const AccountException(AccountFailureKind.rateLimited),
      );
      final url = Uri.parse('https://secret-host.example/f.xml');
      expect(await rig.submitter.submit(url), isNull);
      expect(await rig.submitter.submit(url), isNull);
      expect(rig.sent, hasLength(1));
      expect(rig.logs.join(), isNot(contains('secret-host')));
    });

    test('an unexpected error is swallowed too', () async {
      final rig = Rig(error: StateError('https://secret-host.example/f.xml'));
      expect(
        await rig.submitter.submit(
          Uri.parse('https://secret-host.example/f.xml'),
        ),
        isNull,
      );
      expect(rig.logs.join(), isNot(contains('secret-host')));
    });
  });
}
