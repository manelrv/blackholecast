import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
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

Episode episode({String? description, Uri? image}) => Episode(
  guid: 'guid-1',
  title: 'Pilot',
  description: description,
  imageUrl: image,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/1.mp3')),
);

void main() {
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
}
