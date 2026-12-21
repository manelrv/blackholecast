import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
  Future<SharedItem?> byCode(String code) async {
    asked.add(code);
    if (failure != null) throw failure!;
    return result;
  }
}
