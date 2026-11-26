import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/sponsor_chapters.dart';
import 'package:flutter_test/flutter_test.dart';

Chapter ch(int seconds, String title, {int? end}) => Chapter(
  start: Duration(seconds: seconds),
  title: title,
  end: end == null ? null : Duration(seconds: end),
);

void main() {
  group('isSponsorTitle', () {
    test('every built-in word matches', () {
      for (final word in sponsorWords) {
        expect(isSponsorTitle(word), isTrue, reason: word);
      }
      expect(sponsorWords, hasLength(20));
    });

    test('case and accents do not matter', () {
      for (final title in [
        'AD BREAK',
        'Ad break',
        'Publicidad',
        'PUBLICIDAD',
        'Patrocinat',
        'Patrocinadór',
        'Anuncío',
        'Pùblicitat'.replaceFirst('ù', 'u'),
        'Sponsored by Acme',
      ]) {
        expect(isSponsorTitle(title), isTrue, reason: title);
      }
      expect(isSponsorTitle('Públicidad'), isTrue);
    });

    test('whole words only', () {
      for (final title in [
        'Adventure',
        'Bad news',
        'Add-on',
        'Sponsoring',
        'Promotion',
        'Advertising',
        'Anunciar',
        'Broad',
        '',
        '   ',
        'Intro',
      ]) {
        expect(isSponsorTitle(title), isFalse, reason: title);
      }
    });

    test('a word anywhere in the title, split by punctuation or spaces', () {
      expect(isSponsorTitle('Ad'), isTrue);
      expect(isSponsorTitle('Ad: Acme'), isTrue);
      expect(isSponsorTitle('Word from our sponsor!'), isTrue);
      expect(isSponsorTitle('[Ads]'), isTrue);
      expect(isSponsorTitle('Ad-free'), isTrue);
      expect(isSponsorTitle("Today's sponsors"), isTrue);
      expect(isSponsorTitle('Patrocini - Acme'), isTrue);
      expect(isSponsorTitle('Ñ ad'), isTrue);
    });
  });

  group('sponsorSpans', () {
    const ten = Duration(minutes: 10);

    test('a sponsor chapter ends where the next chapter starts', () {
      final spans = sponsorSpans([
        ch(0, 'Intro'),
        ch(60, 'Ad break'),
        ch(90, 'Main'),
      ], ten);
      expect(spans, [
        const SponsorSpan(Duration(seconds: 60), Duration(seconds: 90)),
      ]);
    });

    test('consecutive sponsor chapters merge', () {
      final spans = sponsorSpans([
        ch(0, 'Intro'),
        ch(60, 'Ad'),
        ch(80, 'Sponsor'),
        ch(100, 'Main'),
        ch(200, 'Promo'),
        ch(230, 'Outro'),
      ], ten);
      expect(spans, [
        const SponsorSpan(Duration(seconds: 60), Duration(seconds: 100)),
        const SponsorSpan(Duration(seconds: 200), Duration(seconds: 230)),
      ]);
    });

    test('the last chapter ends with the episode', () {
      final spans = sponsorSpans([ch(0, 'Main'), ch(500, 'Sponsors')], ten);
      expect(spans, [const SponsorSpan(Duration(seconds: 500), ten)]);
    });

    test('the last chapter without a known end gives no span', () {
      expect(sponsorSpans([ch(0, 'Main'), ch(500, 'Sponsors')], null), isEmpty);
    });

    test('the last chapter uses its own end when shorter than the episode', () {
      final spans = sponsorSpans([ch(0, 'Main'), ch(500, 'Ad', end: 560)], ten);
      expect(spans, [
        const SponsorSpan(Duration(seconds: 500), Duration(seconds: 560)),
      ]);
    });

    test('chapters out of order are sorted; none or no sponsor is empty', () {
      expect(sponsorSpans(const [], ten), isEmpty);
      expect(sponsorSpans([ch(0, 'Main'), ch(60, 'Outro')], ten), isEmpty);
      final spans = sponsorSpans([
        ch(90, 'Main'),
        ch(60, 'Ad'),
        ch(0, 'Intro'),
      ], ten);
      expect(spans, [
        const SponsorSpan(Duration(seconds: 60), Duration(seconds: 90)),
      ]);
    });

    test('a span past the duration is cut at it; an empty one is dropped', () {
      final spans = sponsorSpans([
        ch(0, 'Main'),
        ch(590, 'Ad'),
        ch(700, 'Ad'),
      ], ten);
      expect(spans, [const SponsorSpan(Duration(seconds: 590), ten)]);
    });

    test('contains tells where a position is', () {
      const span = SponsorSpan(Duration(seconds: 60), Duration(seconds: 90));
      expect(span.contains(const Duration(seconds: 59)), isFalse);
      expect(span.contains(const Duration(seconds: 60)), isTrue);
      expect(span.contains(const Duration(seconds: 89)), isTrue);
      expect(span.contains(const Duration(seconds: 90)), isFalse);
    });
  });

  group('S2 matcher contract', () {
    test('S2 literal words, exact tokens and Unicode accents', () {
      const words =
          'ad ads advert advertisement sponsor sponsors sponsored sponsorship promo publicidad anuncio anuncios patrocinio patrocinado patrocinador publicitat anunci anuncis patrocini patrocinat';
      expect(sponsorWords, words.split(' '));
      for (final word in words.split(' ')) {
        expect(
          isSponsorTitle('– [${word.toUpperCase()}]!'),
          isTrue,
          reason: word,
        );
      }
      for (final title in [
        'Adventure',
        'Bad news',
        'Adaptation',
        'Promotional?',
        'Ad2',
        '',
      ]) {
        expect(isSponsorTitle(title), isFalse, reason: title);
      }
      expect(
        isSponsorTitle('Ánuncio'),
        isTrue,
        reason: 'decomposed acute accent',
      );
    });

    test('S2 whole word boundaries are not broken by non-ASCII letters', () {
      expect(isSponsorTitle('Sponsorż'), isFalse);
    });
  });
}
