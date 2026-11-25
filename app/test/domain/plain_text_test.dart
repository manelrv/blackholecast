import 'package:blackholecast/domain/plain_text.dart';
import 'package:blackholecast/domain/timestamps.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decodeHtmlEntities', () {
    test('decodes the accented words of a real feed', () {
      expect(
        decodeHtmlEntities(
          'Satan&aacute;s c&oacute;mic m&uacute;sica tambi&eacute;n '
          'coca&iacute;na est&aacute; re&ntilde;ida &iquest;Lo eres '
          't&uacute;? dec&iacute;a aqu&eacute;l esp&iacute;ritu',
        ),
        'Satanás cómic música también cocaína está reñida ¿Lo eres tú? '
        'decía aquél espíritu',
      );
    });

    test('decodes the Latin-1 range and the typographic set', () {
      expect(
        decodeHtmlEntities('&nbsp;&copy;&laquo;&frac12;&Agrave;&yuml;&szlig;'),
        '\u00A0©«½Àÿß',
      );
      expect(
        decodeHtmlEntities(
          '&OElig;&oelig;&Scaron;&euro;&trade;&lsquo;&rsquo;&ldquo;&rdquo;'
          '&bull;&hellip;&ndash;&mdash;&rarr;',
        ),
        'ŒœŠ€™‘’“”•…–—→',
      );
    });

    test('decodes numeric entities', () {
      expect(decodeHtmlEntities('&#233; &#xE9; &#x41;'), 'é é A');
    });

    test('leaves unknown names and bad numbers as written', () {
      expect(
        decodeHtmlEntities('&unknown; &#0; &#99999999; &aacute'),
        '&unknown; &#0; &#99999999; &aacute',
      );
    });

    test('decodes once, never recursively', () {
      expect(decodeHtmlEntities('&amp;aacute;'), '&aacute;');
    });
  });

  test('plainTextFromHtml decodes the full named set', () {
    expect(
      plainTextFromHtml('<p>Satan&aacute;s &iquest;s&iacute;?</p>'),
      'Satanás ¿sí?',
    );
  });

  test('removes tags and keeps the text', () {
    expect(plainTextFromHtml('<p>Hello <b>world</b></p>'), 'Hello world');
  });

  test('paragraphs and line breaks become line breaks', () {
    expect(plainTextFromHtml('<p>One</p><p>Two</p>'), 'One\n\nTwo');
    expect(plainTextFromHtml('One<br/>Two<br>Three'), 'One\nTwo\nThree');
  });

  test('decodes common and numeric entities', () {
    expect(
      plainTextFromHtml('Tom &amp; Jerry &lt;3 &#233; &#x41;'),
      'Tom & Jerry <3 é A',
    );
    expect(plainTextFromHtml('&unknown; &#0;'), '&unknown; &#0;');
  });

  test('collapses spaces and long runs of blank lines', () {
    expect(plainTextFromHtml('a   b\n\n\n\n\nc'), 'a b\n\nc');
  });

  test('plain text and empty input pass through', () {
    expect(plainTextFromHtml('Just text'), 'Just text');
    expect(plainTextFromHtml(''), '');
    expect(plainTextFromHtml('<p></p>'), '');
  });

  group('plainTextFromHtml paragraphs', () {
    test('paragraphs that run together in a real feed get a blank line', () {
      const html =
          '<p>Una cuenta de TikTok.</p><p>Durante semanas...</p>'
          '<p>Protagonizadas por menores.</p>Montes explica';
      expect(
        plainTextFromHtml(html),
        'Una cuenta de TikTok.\n\nDurante semanas...\n\n'
        'Protagonizadas por menores.\n\nMontes explica',
      );
    });

    test('an opening <p> without a closing one still breaks', () {
      expect(
        plainTextFromHtml('Intro<p>First<p class="x">Second'),
        'Intro\n\nFirst\n\nSecond',
      );
    });

    test('<br> is a line break, <br><br> a blank line', () {
      expect(plainTextFromHtml('a<br>b<br><br>c<BR />d'), 'a\nb\n\nc\nd');
    });

    test('divs and headings end the line', () {
      expect(
        plainTextFromHtml('<h2>Links</h2><div>one</div><div>two</div>tail'),
        'Links\n\none\ntwo\ntail',
      );
    });

    test('list items become bullets, one per line', () {
      expect(
        plainTextFromHtml(
          '<p>Index</p><ul><li>One</li><li>Two <b>x</b></li></ul>after',
        ),
        'Index\n\n• One\n• Two x\n\nafter',
      );
    });

    test('many breaks collapse to one blank line and the ends are trimmed', () {
      expect(
        plainTextFromHtml('<p>a</p><p></p><p>&nbsp;</p><br><br><br><p>b</p>'),
        'a\n\nb',
      );
    });

    test('timestamp offsets match the text across paragraphs', () {
      final text = plainTextFromHtml(
        '<p>Intro</p><ul><li>0:00 Start</li><li>12:34 Middle</li></ul>'
        '<p>Later at 1:02:03</p>',
      );
      final matches = findTimestamps(text);
      expect(matches.map((m) => text.substring(m.start, m.end)), [
        '0:00',
        '12:34',
        '1:02:03',
      ]);
      expect(matches[1].time, const Duration(minutes: 12, seconds: 34));
    });
  });
}
