import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter_test/flutter_test.dart';

Podcast podcast({
  String feed = 'https://feeds.example.com/alpha.xml',
  String? image = 'https://img.example.com/alpha.jpg',
}) => Podcast(
  feedUrl: Uri.parse(feed),
  title: 'Alpha',
  imageUrl: image == null ? null : Uri.parse(image),
  description: '<p>About <b>Alpha</b></p>',
);

Episode episode({String? description, Uri? image, Duration? duration}) =>
    Episode(
      guid: 'guid-1',
      title: 'Pilot',
      description: description,
      imageUrl: image,
      duration: duration,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/1.mp3')),
    );

void main() {
  test('parseShareLink: malformed percent-decoding is not a link and never '
      'throws; a bad t only drops the start time', () {
    for (final text in [
      'blackholecast://share/%zz',
      'https://share.blackholecast.com/%',
      'https://share.blackholecast.com/abcd%2',
    ]) {
      expect(parseShareLink(text), isNull, reason: text);
    }
    expect(
      parseShareLink('https://share.blackholecast.com/abcd2345x?t=%zz'),
      const ShareLink('abcd2345x'),
    );
  });

  test('feed-only path rules do not drop public artwork (T11 S7)', () {
    const logo = 'https://cdn.example.org/premium/members/logo.jpg';
    const station = RadioStation(
      id: 'curated:rne',
      name: 'RNE',
      streamUrl: 'https://radio.example.org/live',
      favicon: logo,
    );
    expect(
      ShareRequest.podcast(podcast(image: logo)).toJson()['imageUrl'],
      logo,
    );
    expect(ShareRequest.radio(station).toJson()['imageUrl'], logo);
  });

  group('ShareRequest', () {
    test('episode: feed, guid, titles, cover and plain-text notes', () {
      final r = ShareRequest.episode(
        podcast(),
        episode(
          description: '<p>Hello &amp; <b>welcome</b></p><p>Second</p>',
          image: Uri.parse('https://img.example.com/ep.jpg'),
        ),
      );
      expect(r.toJson(), {
        'kind': 'episode',
        'feedUrl': 'https://feeds.example.com/alpha.xml',
        'episodeGuid': 'guid-1',
        'title': 'Pilot',
        'podcastTitle': 'Alpha',
        'imageUrl': 'https://img.example.com/ep.jpg',
        'description': 'Hello & welcome\n\nSecond',
      });
    });

    test('episode without its own cover uses the podcast cover', () {
      final r = ShareRequest.episode(podcast(), episode());
      expect(r.toJson()['imageUrl'], 'https://img.example.com/alpha.jpg');
      expect(r.toJson().containsKey('description'), isFalse);
    });

    test('episode: the length in whole seconds when the feed says it', () {
      final json = ShareRequest.episode(
        podcast(),
        episode(
          duration: const Duration(minutes: 58, seconds: 24, milliseconds: 900),
        ),
      ).toJson();
      expect(json['durationSeconds'], 3504);
    });

    test('episode: an unknown or out-of-range length is left out', () {
      for (final d in [
        null,
        Duration.zero,
        const Duration(milliseconds: 400),
        const Duration(days: 2, seconds: 1),
      ]) {
        final json = ShareRequest.episode(
          podcast(),
          episode(duration: d),
        ).toJson();
        expect(json.containsKey('durationSeconds'), isFalse, reason: '$d');
      }
      expect(
        ShareRequest.episode(
          podcast(),
          episode(duration: const Duration(days: 2)),
        ).toJson()['durationSeconds'],
        172800,
      );
    });

    test('podcast and radio never send a length', () {
      expect(
        ShareRequest.podcast(podcast()).toJson().containsKey('durationSeconds'),
        isFalse,
      );
    });

    test('podcast: feed, title, cover and plain-text description', () {
      expect(ShareRequest.podcast(podcast()).toJson(), {
        'kind': 'podcast',
        'feedUrl': 'https://feeds.example.com/alpha.xml',
        'title': 'Alpha',
        'imageUrl': 'https://img.example.com/alpha.jpg',
        'description': 'About Alpha',
      });
    });

    test('radio: station id, name and logo', () {
      const station = RadioStation(
        id: 'curated:rne',
        name: 'Radio Uno',
        streamUrl: 'https://live.test/uno',
        favicon: 'https://img.example.com/uno.png',
      );
      expect(ShareRequest.radio(station).toJson(), {
        'kind': 'radio',
        'stationId': 'curated:rne',
        'title': 'Radio Uno',
        'imageUrl': 'https://img.example.com/uno.png',
      });
    });

    test('the description is cut to 300 characters', () {
      final long = 'á' * 500;
      final d =
          ShareRequest.episode(
                podcast(),
                episode(description: long),
              ).toJson()['description']
              as String;
      expect(d.runes.length, 300);
      expect(d.endsWith('…'), isTrue);
    });

    test('a cover with a secret-looking query is left out', () {
      final r = ShareRequest.podcast(
        podcast(image: 'https://img.example.com/a.jpg?token=abc'),
      );
      expect(r.toJson().containsKey('imageUrl'), isFalse);
    });
  });

  group('isShareableFeed', () {
    test('a public feed is shareable', () {
      expect(
        isShareableFeed(Uri.parse('https://feeds.example.com/a.xml')),
        isTrue,
      );
    });

    test('My files, userinfo and secret-looking URLs are not', () {
      expect(
        isShareableFeed(Uri.parse('blackholecast-local://my-files')),
        isFalse,
      );
      expect(
        isShareableFeed(Uri.parse('https://u:p@feeds.example.com/a.xml')),
        isFalse,
      );
      expect(
        isShareableFeed(Uri.parse('https://feeds.example.com/a.xml?token=x')),
        isFalse,
      );
    });
  });

  group('shareLinkAt', () {
    test('adds t in whole seconds', () {
      final link = Uri.parse('https://share.blackholecast.com/k3m9x2tqa');
      expect(
        shareLinkAt(
          link,
          const Duration(minutes: 12, seconds: 30, milliseconds: 900),
        ).toString(),
        'https://share.blackholecast.com/k3m9x2tqa?t=750',
      );
    });
  });

  group('parseShareLink', () {
    test('an https link on the share host gives the code', () {
      final link = parseShareLink('https://share.blackholecast.com/k3m9x2abq');
      expect(link, const ShareLink('k3m9x2abq'));
      expect(link!.startAt, isNull);
    });

    test('the custom scheme is the same link', () {
      expect(
        parseShareLink('blackholecast://share/k3m9x2abq'),
        const ShareLink('k3m9x2abq'),
      );
    });

    test('t is the start of an episode in seconds', () {
      expect(
        parseShareLink('https://share.blackholecast.com/k3m9x2abq?t=750'),
        const ShareLink('k3m9x2abq', startAt: Duration(seconds: 750)),
      );
      expect(
        parseShareLink('blackholecast://share/k3m9x2abq?t=90'),
        const ShareLink('k3m9x2abq', startAt: Duration(seconds: 90)),
      );
    });

    test('a bad t is dropped and the link still opens', () {
      for (final t in ['', 'abc', '-5', '1.5', '0', '1234567', '12s']) {
        expect(
          parseShareLink('https://share.blackholecast.com/k3m9x2abq?t=$t'),
          const ShareLink('k3m9x2abq'),
          reason: 't=$t',
        );
      }
    });

    test('a trailing slash, other query and a fragment are tolerated', () {
      expect(
        parseShareLink('https://share.blackholecast.com/k3m9x2abq/?utm=1#x'),
        const ShareLink('k3m9x2abq'),
      );
      expect(
        parseShareLink('  https://SHARE.blackholecast.com/k3m9x2abq  '),
        const ShareLink('k3m9x2abq'),
      );
    });

    test('anything that is not one of our links is refused', () {
      for (final text in [
        null,
        '',
        'not a url',
        'http://share.blackholecast.com/k3m9x2abq',
        'https://blackholecast.com/k3m9x2abq',
        'https://share.blackholecast.com.evil.example/k3m9x2abq',
        'https://evil.example/share.blackholecast.com/k3m9x2abq',
        'https://user@share.blackholecast.com/k3m9x2abq',
        'https://share.blackholecast.com:8443/k3m9x2abq',
        'https://share.blackholecast.com/',
        'https://share.blackholecast.com/k3m9x2abq/cover',
        'https://share.blackholecast.com/short',
        'https://share.blackholecast.com/waytoolongcodehere',
        'https://share.blackholecast.com/K3M9X2ABQ',
        'https://share.blackholecast.com/k3m9x2a-q',
        'https://share.blackholecast.com/.well-known',
        'blackholecast://player',
        'blackholecast://share',
        'blackholecast://share/',
        'blackholecast://other/k3m9x2abq',
        'blackholecast://share/k3m9x2abq/extra',
        'ftp://share.blackholecast.com/k3m9x2abq',
      ]) {
        expect(parseShareLink(text), isNull, reason: '$text');
      }
    });
  });

  group('resolveShareLink', () {
    SharedItem item(SharedKind kind) => SharedItem(
      kind: kind,
      code: 'k3m9x2abq',
      title: 'T',
      feedUrl: Uri.parse('https://example.com/feed.xml'),
      episodeGuid: kind == SharedKind.episode ? 'g1' : null,
      stationId: kind == SharedKind.radio ? 'curated:rne' : null,
    );

    test('an episode keeps the minute of the link', () async {
      final api = _Api(item(SharedKind.episode));
      final outcome = await resolveShareLink(
        api,
        const ShareLink(
          'k3m9x2abq',
          startAt: Duration(minutes: 12, seconds: 30),
        ),
      );
      expect(outcome, isA<ShareOpenEpisode>());
      outcome as ShareOpenEpisode;
      expect(outcome.item.episodeGuid, 'g1');
      expect(outcome.startAt, const Duration(minutes: 12, seconds: 30));
      expect(api.asked, ['k3m9x2abq']);
    });

    test('a podcast ignores the minute', () async {
      final outcome = await resolveShareLink(
        _Api(item(SharedKind.podcast)),
        const ShareLink('k3m9x2abq', startAt: Duration(seconds: 5)),
      );
      expect(outcome, isA<ShareOpenPodcast>());
    });

    test('a radio station', () async {
      final outcome = await resolveShareLink(
        _Api(item(SharedKind.radio)),
        const ShareLink('k3m9x2abq'),
      );
      expect(outcome, isA<ShareOpenRadio>());
      expect((outcome as ShareOpenRadio).item.stationId, 'curated:rne');
    });

    test('an unknown code is not found', () async {
      final outcome = await resolveShareLink(
        _Api(null),
        const ShareLink('k3m9x2abq'),
      );
      expect(outcome, isA<ShareUnavailable>());
      expect((outcome as ShareUnavailable).reason, ShareFailure.notFound);
    });

    test('a failing call is a failure, not a not found', () async {
      final outcome = await resolveShareLink(
        _Api(
          null,
          failure: const SearchException(SearchErrorKind.network, 'x'),
        ),
        const ShareLink('k3m9x2abq'),
      );
      expect((outcome as ShareUnavailable).reason, ShareFailure.failed);
    });
  });
}

class _Api implements ShareApi {
  _Api(this.result, {this.failure});

  final SharedItem? result;
  final Object? failure;
  final asked = <String>[];

  @override
  Future<Uri> create(ShareRequest request) =>
      throw UnimplementedError('not used by these tests');

  @override
  Future<SharedItem?> byCode(String code) async {
    asked.add(code);
    if (failure != null) throw failure!;
    return result;
  }
}
